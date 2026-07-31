package transfer

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"time"

	"github.com/photomate/desktop-go/internal/archive"
	"github.com/photomate/desktop-go/internal/device"
	"github.com/photomate/desktop-go/internal/logx"
	"github.com/photomate/desktop-go/internal/store"
	"github.com/photomate/desktop-go/internal/syncindex"
	proto "github.com/photomate/protocol-go"
)

type UIEvent struct {
	Kind              string
	Progress          proto.BatchProgress
	Summary           proto.BatchCompleteMsg
	ConnectedDevice   string
	ConnectedDeviceID string
	DisconnectedID    string
	RemoteIP          string
	Error             string
}

type Coordinator struct {
	archive    *archive.Service
	index      *syncindex.Service
	chunkStore *store.ChunkStore

	deviceID   string
	deviceName string

	mu         sync.Mutex
	sessions   map[string]*Session // sessionToken -> session
	dataTokens map[string]string   // sessionToken for data conn
	events     chan UIEvent

	signalLn net.Listener
	dataLn   net.Listener

	signalPort int
	dataPort   int

	// reTransferIfDeleted 与配置同步；手机 BatchInit.Overwrite=true 时本批次强制不秒传。
	reTransferIfDeleted bool
}

type Session struct {
	token      string
	deviceID   string
	deviceName string
	platform   string
	conn       net.Conn
	state      proto.SessionState
	batch      *BatchContext
	lastBeat   time.Time
	locks      *sessionLocks
	maxStreams int
	lastUIProgress time.Time
	lastMobileProgress time.Time
	batchInitBusy bool
}

type BatchContext struct {
	init        proto.BatchInit
	files       map[string]proto.FileMetaV2
	skip        map[string]bool
	chunkTrack  map[string]*fileChunkTracker
	mu          sync.Mutex
	completed   int
	totalBytes  int64
	doneBytes   int64
	started     time.Time
	currentName string
	cancelled   bool
}

func NewCoordinator(arch *archive.Service, idx *syncindex.Service, cs *store.ChunkStore, deviceID, deviceName string) *Coordinator {
	return &Coordinator{
		archive:    arch,
		index:      idx,
		chunkStore: cs,
		deviceID:   deviceID,
		deviceName: deviceName,
		sessions:   map[string]*Session{},
		dataTokens: map[string]string{},
		events:     make(chan UIEvent, 64),
		signalPort: proto.SignalPort,
		dataPort:   proto.DataPort,
	}
}

// SetReTransferIfDeleted 同步桌面「删除后允许再次接收」开关（不影响已建立会话的协议兼容）。
func (c *Coordinator) SetReTransferIfDeleted(v bool) {
	c.mu.Lock()
	c.reTransferIfDeleted = v
	c.mu.Unlock()
}

func (c *Coordinator) Events() <-chan UIEvent { return c.events }

func (c *Coordinator) emit(ev UIEvent) {
	switch ev.Kind {
	case "transfer_progress":
		select {
		case c.events <- ev:
		default:
		}
	default:
		c.events <- ev
	}
}

func (c *Coordinator) Start(ctx context.Context) error {
	var err error
	addr4 := fmt.Sprintf("0.0.0.0:%d", c.signalPort)
	c.signalLn, err = net.Listen("tcp4", addr4)
	if err != nil {
		return fmt.Errorf("信令端口 %d 监听失败（可能被其他程序占用）: %w", c.signalPort, err)
	}
	dataAddr4 := fmt.Sprintf("0.0.0.0:%d", c.dataPort)
	c.dataLn, err = net.Listen("tcp4", dataAddr4)
	if err != nil {
		_ = c.signalLn.Close()
		return fmt.Errorf("数据端口 %d 监听失败: %w", c.dataPort, err)
	}
	go c.acceptSignal(ctx)
	go c.acceptData(ctx)
	go c.heartbeatLoop(ctx)
	logx.InfoKey("TRANSFER", "log.transfer.listeners", map[string]any{
		"Signal": c.signalLn.Addr().String(),
		"Data":   c.dataLn.Addr().String(),
	})
	return nil
}

func (c *Coordinator) Stop() {
	if c.signalLn != nil {
		_ = c.signalLn.Close()
	}
	if c.dataLn != nil {
		_ = c.dataLn.Close()
	}
}

func (c *Coordinator) acceptSignal(ctx context.Context) {
	for {
		conn, err := c.signalLn.Accept()
		if err != nil {
			return
		}
		logx.InfoKey("TRANSFER", "log.transfer.signal_accept", map[string]any{"Remote": conn.RemoteAddr().String()})
		go c.handleSignalConn(ctx, conn)
	}
}

func (c *Coordinator) acceptData(ctx context.Context) {
	for {
		conn, err := c.dataLn.Accept()
		if err != nil {
			return
		}
		logx.InfoKey("TRANSFER", "log.transfer.data_accept", map[string]any{"Remote": conn.RemoteAddr().String()})
		go c.handleDataConn(ctx, conn)
	}
}

func (c *Coordinator) handleSignalConn(ctx context.Context, conn net.Conn) {
	defer conn.Close()
	remote := conn.RemoteAddr().String()
	_ = conn.SetDeadline(time.Now().Add(proto.HandshakeTimeout * time.Second))
	frame, err := proto.ReadFrame(conn)
	if err != nil {
		// 本机空连接（旧版探活 Dial+Close）不刷 WARN
		if isLocalEmptyProbe(remote, err) {
			return
		}
		logx.WarnKey("TRANSFER", "log.transfer.signal_handshake_read_err", map[string]any{"Remote": remote, "Error": err.Error()})
		return
	}
	if frame.Type != proto.MsgHandshakeReq {
		logx.WarnKey("TRANSFER", "log.transfer.signal_unexpected_frame", map[string]any{
			"Type": fmt.Sprintf("%04x", frame.Type), "Remote": remote,
		})
		return
	}
	req, err := proto.DecodeJSON[proto.HandshakeReq](frame.Payload)
	if err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.signal_handshake_decode_err", map[string]any{"Remote": remote, "Error": err.Error()})
		return
	}

	maxStreams := proto.WifiMaxStreams
	switch req.NetworkType {
	case proto.NetCellular:
		maxStreams = proto.CellularMaxStreams
	case proto.NetUSB:
		maxStreams = proto.UsbMaxStreams
	}

	// 发现层探活：仅回复握手，不占用会话/UI
	if strings.HasPrefix(req.SessionID, "probe-") {
		probeToken := fmt.Sprintf("%x", sha256.Sum256([]byte("probe-"+req.SessionID+req.DeviceID)))
		probeRsp, _ := proto.EncodeJSON(proto.HandshakeRsp{
			ProtocolVersion: proto.ProtocolVersion,
			DeviceID:        c.deviceID,
			DeviceName:      c.deviceName,
			Platform:        device.Platform(),
			SessionToken:    probeToken,
			MaxStreams:      maxStreams,
			ImageChunkSize:  proto.ImageChunkSize,
			VideoChunkSize:  proto.VideoChunkSize,
			DataPort:        proto.DataPort,
			ArchivePath:     c.archive.Root(),
			IndexEpoch:      c.index.Epoch(),
		})
		_ = proto.WriteFrame(conn, proto.MsgHandshakeRsp, probeRsp)
		c.emit(UIEvent{
			Kind:              "mobile_discovered",
			ConnectedDevice:   req.DeviceName,
			ConnectedDeviceID: req.DeviceID,
			RemoteIP:          remoteIPFromAddr(remote),
		})
		return
	}

	token := fmt.Sprintf("%x", sha256.Sum256([]byte(req.SessionID+req.DeviceID+time.Now().String())))

	// 同设备重复连接时关闭旧会话，避免多会话干扰
	c.mu.Lock()
	for t, old := range c.sessions {
		if old.deviceID == req.DeviceID && t != token {
			logx.InfoKey("TRANSFER", "log.transfer.close_prev_session", map[string]any{"DeviceID": req.DeviceID})
			_ = old.conn.Close()
			delete(c.sessions, t)
			delete(c.dataTokens, t)
		}
	}
	c.mu.Unlock()

	sess := &Session{
		token:      token,
		deviceID:   req.DeviceID,
		deviceName: req.DeviceName,
		platform:   req.Platform,
		conn:       conn,
		state:      proto.StateHandshake,
		lastBeat:   time.Now(),
	}
	c.mu.Lock()
	c.sessions[token] = sess
	c.dataTokens[token] = token
	c.mu.Unlock()

	sess.maxStreams = maxStreams
	sess.locks = &sessionLocks{}

	rspPayload, _ := proto.EncodeJSON(proto.HandshakeRsp{
		ProtocolVersion: proto.ProtocolVersion,
		DeviceID:        c.deviceID,
		DeviceName:      c.deviceName,
		Platform:        device.Platform(),
		SessionToken:    token,
		MaxStreams:      maxStreams,
		ImageChunkSize:  proto.ImageChunkSize,
		VideoChunkSize:  proto.VideoChunkSize,
		DataPort:        proto.DataPort,
		ArchivePath:     c.archive.Root(),
		IndexEpoch:      c.index.Epoch(),
	})
	_ = conn.SetDeadline(time.Time{})
	sess.state = proto.StateBatchInit

	if err := c.writeSignal(sess, proto.MsgHandshakeRsp, rspPayload); err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.signal_handshake_rsp_err", map[string]any{"Remote": remote, "Error": err.Error()})
		return
	}

	c.emit(UIEvent{
		Kind:              "device_connected",
		ConnectedDevice:   req.DeviceName,
		ConnectedDeviceID: req.DeviceID,
		RemoteIP:          remoteIPFromAddr(remote),
	})
	logx.InfoKey("TRANSFER", "log.transfer.signal_handshake_ok", map[string]any{
		"Remote": remote, "Device": req.DeviceName, "Network": req.NetworkType,
	})

	c.emitLoop(ctx, sess)
}

func (c *Coordinator) emitLoop(ctx context.Context, sess *Session) {
	defer func() {
		c.mu.Lock()
		delete(c.sessions, sess.token)
		delete(c.dataTokens, sess.token)
		c.mu.Unlock()
		c.emit(UIEvent{Kind: "device_disconnected", DisconnectedID: sess.deviceID})
	}()

	for {
		select {
		case <-ctx.Done():
			return
		default:
		}
		_ = sess.conn.SetReadDeadline(time.Now().Add(60 * time.Second))
		frame, err := proto.ReadFrame(sess.conn)
		if err != nil {
			logx.InfoKey("TRANSFER", "log.transfer.signal_session_closed", map[string]any{
				"Device": sess.deviceName, "Remote": sess.conn.RemoteAddr().String(), "Error": err.Error(),
			})
			return
		}
		sess.lastBeat = time.Now()
		switch frame.Type {
		case proto.MsgHeartbeat:
			_ = c.writeSignal(sess, proto.MsgHeartbeatAck, nil)
		case proto.MsgBatchInit:
			payload := append([]byte(nil), frame.Payload...)
			go c.onBatchInitAsync(sess, payload)
		case proto.MsgDataChunk:
			if sess.batch != nil && !sess.batch.cancelled {
				c.handleChunk(sess.token, frame.Payload)
			}
		case proto.MsgControl:
			c.onControl(sess, frame.Payload)
		default:
		}
	}
}

func (c *Coordinator) onBatchInitAsync(sess *Session, payload []byte) {
	c.mu.Lock()
	if sess.batchInitBusy {
		c.mu.Unlock()
		return
	}
	sess.batchInitBusy = true
	sess.lastBeat = time.Now()
	c.mu.Unlock()
	defer func() {
		c.mu.Lock()
		sess.batchInitBusy = false
		c.mu.Unlock()
	}()
	c.onBatchInit(sess, payload)
}

func (c *Coordinator) onBatchInit(sess *Session, payload []byte) {
	init, err := proto.DecodeJSON[proto.BatchInit](payload)
	if err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.batch_init_decode_err", map[string]any{"Error": err.Error()})
		return
	}
	logx.InfoKey("TRANSFER", "log.transfer.batch_init", map[string]any{
		"BatchID": init.BatchID, "Files": init.FileCount, "Bytes": init.TotalBytes,
		"Overwrite": init.Overwrite,
	})
	sess.state = proto.StateBatchInit
	batch := &BatchContext{
		init:       init,
		files:      map[string]proto.FileMetaV2{},
		skip:       map[string]bool{},
		totalBytes: init.TotalBytes,
		started:    time.Now(),
	}
	// 手机强制覆盖：本批次不做秒传跳过；否则按索引（含「删除后是否再传」策略）决定。
	forceReceive := init.Overwrite
	for _, f := range init.Files {
		batch.files[f.FileID] = f
		if forceReceive {
			continue
		}
		if c.index.HasHash(f.SHA256, f.Size) {
			batch.skip[f.FileID] = true
			batch.completed++
			batch.doneBytes += f.Size
		}
	}
	sess.batch = batch
	sess.state = proto.StateTransferRunning

	missing := map[string][]int{}
	pendingFiles := make([]store.FileState, 0, len(init.Files))
	for _, f := range init.Files {
		if batch.skip[f.FileID] {
			continue
		}
		st := store.FileState{
			BatchID: init.BatchID, FileID: f.FileID, FileName: f.Name,
			Size: f.Size, SHA256: f.SHA256, ChunkSize: f.ChunkSize,
			ChunkCount: f.ChunkCount, FinalPath: c.archive.PathFor(f),
			PartDir: filepath.Join(c.archive.Root(), ".parts", init.BatchID, f.FileID),
		}
		pendingFiles = append(pendingFiles, st)

		// 断点：仅在「部分已收」时续传；分片齐全却未落盘视为脏数据，清空后全量重收
		if prev, ok := c.chunkStore.GetFile(init.BatchID, f.FileID); ok && !prev.Completed {
			m := c.chunkStore.MissingChunks(init.BatchID, f.FileID, f.ChunkCount)
			if len(m) > 0 && len(m) < f.ChunkCount {
				missing[f.FileID] = m
			} else if len(m) == 0 {
				_ = c.chunkStore.ClearChunks(init.BatchID, f.FileID, f.ChunkCount)
			}
		}
	}
	if len(pendingFiles) > 0 {
		_ = c.chunkStore.SaveFiles(pendingFiles)
	}

	// 最终文件已存在：直接秒传（强制覆盖时不跳过，后续 merge 会替换）
	if !forceReceive {
		for _, f := range init.Files {
			if batch.skip[f.FileID] {
				continue
			}
			st, ok := c.chunkStore.GetFile(init.BatchID, f.FileID)
			if !ok || st.Completed {
				continue
			}
			if _, err := os.Stat(st.FinalPath); err == nil {
				st.Completed = true
				_ = c.chunkStore.SaveFile(st)
				batch.skip[f.FileID] = true
				batch.completed++
				batch.doneBytes += f.Size
			}
		}
	}

	initChunkTrackers(batch, init.BatchID, init.Files, func(batchID, fileID string, chunkCount int) map[int]bool {
		st, ok := c.chunkStore.GetFile(batchID, fileID)
		if !ok || st.Completed {
			return nil
		}
		miss := c.chunkStore.MissingChunks(batchID, fileID, chunkCount)
		// 仅恢复「部分已收」；齐全或全缺都从空位图开始，避免误判已收齐触发 hash mismatch
		if len(miss) == 0 || len(miss) >= chunkCount {
			return nil
		}
		missingSet := make(map[int]bool, len(miss))
		for _, idx := range miss {
			missingSet[idx] = true
		}
		got := make(map[int]bool, chunkCount-len(miss))
		for i := 0; i < chunkCount; i++ {
			if !missingSet[i] {
				got[i] = true
			}
		}
		return got
	})

	skipIDs := make([]string, 0, len(batch.skip))
	for id := range batch.skip {
		skipIDs = append(skipIDs, id)
	}
	ack, _ := proto.EncodeJSON(proto.BatchInitAck{
		BatchID: init.BatchID, Accepted: true,
		SkipFileIDs: skipIDs, MissingChunks: missing,
	})
	c.mu.Lock()
	stillActive := c.sessions[sess.token] == sess
	c.mu.Unlock()
	if !stillActive {
		return
	}
	if err := c.writeSignal(sess, proto.MsgBatchInitAck, ack); err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.batch_ack_write_err", map[string]any{
			"BatchID": init.BatchID, "Error": err.Error(),
		})
		return
	}

	total := batch.totalBytes
	if total <= 0 {
		total = 1
	}
	startProgress := proto.BatchProgress{
		BatchID:          init.BatchID,
		TotalBytes:       total,
		FilesTotal:       len(init.Files),
		FilesCompleted:   batch.completed,
		CurrentFileName:  "准备接收…",
	}
	if batch.doneBytes > 0 {
		startProgress.TransferredBytes = batch.doneBytes
		startProgress.Progress = float64(batch.doneBytes) / float64(total)
	}
	c.emit(UIEvent{Kind: "transfer_started", Progress: startProgress})
	logx.InfoKey("TRANSFER", "log.transfer.batch_ack_sent", map[string]any{
		"Files": len(init.Files), "Skip": len(skipIDs),
	})

	c.emitProgress(sess, "")

	if batch.completed >= len(init.Files) {
		c.finishBatch(sess, nil)
	}
}

func (c *Coordinator) onControl(sess *Session, payload []byte) {
	msg, err := proto.DecodeJSON[proto.ControlMsg](payload)
	if err != nil || sess.batch == nil {
		return
	}
	switch msg.Action {
	case "cancel":
		sess.batch.cancelled = true
		c.chunkStore.CleanupBatch(msg.BatchID)
		c.emit(UIEvent{Kind: "transfer_cancelled"})
	case "pause":
		sess.state = proto.StateTransferPaused
	case "resume":
		sess.state = proto.StateTransferRunning
	}
}

func (c *Coordinator) handleDataConn(ctx context.Context, conn net.Conn) {
	defer conn.Close()
	remote := conn.RemoteAddr().String()
	// 首帧携带 sessionToken（JSON）
	_ = conn.SetReadDeadline(time.Now().Add(10 * time.Second))
	frame, err := proto.ReadFrame(conn)
	if err != nil {
		if isLocalEmptyProbe(remote, err) {
			return
		}
		logx.WarnKey("TRANSFER", "log.transfer.data_auth_read_err", map[string]any{"Remote": remote, "Error": err.Error()})
		return
	}
	if frame.Type != proto.MsgHandshakeReq {
		logx.WarnKey("TRANSFER", "log.transfer.data_unexpected_frame", map[string]any{
			"Type": fmt.Sprintf("%04x", frame.Type), "Remote": remote,
		})
		return
	}
	var auth struct {
		SessionToken string `json:"sessionToken"`
	}
	if err := json.Unmarshal(frame.Payload, &auth); err != nil || auth.SessionToken == "" {
		logx.WarnKey("TRANSFER", "log.transfer.data_auth_decode_err", map[string]any{"Remote": remote, "Error": err.Error()})
		return
	}
	c.mu.Lock()
	sess, ok := c.sessions[auth.SessionToken]
	if ok && sess.locks != nil {
		sess.locks.dataConns++
	}
	c.mu.Unlock()
	if !ok {
		logx.WarnKey("TRANSFER", "log.transfer.data_unknown_session", map[string]any{"Remote": remote})
		return
	}
	logx.InfoKey("TRANSFER", "log.transfer.data_channel_ready", map[string]any{
		"Remote": remote, "Device": sess.deviceName,
	})
	_ = conn.SetDeadline(time.Time{})

	for {
		select {
		case <-ctx.Done():
			return
		default:
		}
		frame, err := proto.ReadFrame(conn)
		if err != nil {
			return
		}
		if frame.Type != proto.MsgDataChunk {
			continue
		}
		c.handleChunk(auth.SessionToken, frame.Payload)
	}
}

func (c *Coordinator) handleChunk(sessionToken string, payload []byte) {
	h, data, err := proto.ParseDataChunkFrame(payload)
	if err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.chunk_parse_err", map[string]any{"Error": err.Error()})
		return
	}

	c.mu.Lock()
	var sess *Session
	for _, s := range c.sessions {
		if s.token == sessionToken {
			sess = s
			break
		}
	}
	c.mu.Unlock()
	if sess == nil || sess.batch == nil || sess.batch.cancelled {
		return
	}
	if !proto.IDBytesMatch(sess.batch.init.BatchID, h.BatchID) {
		logx.WarnKey("TRANSFER", "log.transfer.chunk_batch_mismatch", map[string]any{"BatchID": sess.batch.init.BatchID})
		return
	}

	batchID := sess.batch.init.BatchID

	var f proto.FileMetaV2
	var fileID string
	for id, meta := range sess.batch.files {
		if proto.IDBytesMatch(id, h.FileID) {
			f = meta
			fileID = id
			break
		}
	}
	if fileID == "" || sess.batch.skip[fileID] {
		logx.WarnKey("TRANSFER", "log.transfer.chunk_unknown_file", map[string]any{
			"BatchID": batchID, "Index": h.ChunkIndex,
		})
		if fileID != "" {
			// 秒传跳过的文件：确认 ACK，避免手机空等
			c.sendChunkAck(sess, batchID, fileID, int(h.ChunkIndex), true)
		}
		return
	}

	sum := sha256.Sum256(data)
	if hex.EncodeToString(sum[:]) != hex.EncodeToString(h.Hash[:]) {
		logx.WarnKey("TRANSFER", "log.transfer.chunk_hash_mismatch", map[string]any{
			"FileID": fileID, "Index": h.ChunkIndex,
		})
		c.sendChunkAck(sess, batchID, fileID, int(h.ChunkIndex), false)
		return
	}

	duplicate := sess.batch.chunkAlreadyReceived(fileID, h.ChunkIndex)
	if !duplicate {
		partPath := c.chunkStore.PartPath(batchID, fileID, int(h.ChunkIndex))
		if err := os.WriteFile(partPath, data, 0o644); err != nil {
			logx.WarnKey("TRANSFER", "log.transfer.chunk_write_err", map[string]any{
				"FileID": fileID, "Index": h.ChunkIndex, "Error": err.Error(),
			})
			c.sendChunkAck(sess, batchID, fileID, int(h.ChunkIndex), false)
			return
		}
		_ = c.chunkStore.MarkChunk(batchID, fileID, int(h.ChunkIndex))
	}

	if h.ChunkIndex == 0 || h.ChunkIndex%20 == 0 {
		logx.InfoKey("TRANSFER", "log.transfer.chunk_progress", map[string]any{
			"BatchID": batchID, "FileID": fileID, "Index": h.ChunkIndex, "Bytes": len(data),
		})
	}

	sess.batch.mu.Lock()
	sess.batch.currentName = f.Name
	sess.batch.mu.Unlock()

	var fileComplete bool
	if !duplicate {
		fileComplete = sess.batch.recordChunk(fileID, h.ChunkIndex, len(data))
	} else {
		fileComplete = sess.batch.fileIsComplete(fileID)
	}

	// 先 ACK 再推进度，避免进度帧挤占信令导致手机 CHUNK_ACK 超时
	c.sendChunkAck(sess, batchID, fileID, int(h.ChunkIndex), true)
	c.emitProgress(sess, f.Name)

	if fileComplete {
		if c.tryBeginMerge(sess, fileID) {
			go c.mergeFile(sess, f, fileID)
		}
	}
}

func (c *Coordinator) sendChunkAck(sess *Session, batchID, fileID string, index int, ok bool) {
	if fileID == "" {
		return
	}
	ack, _ := proto.EncodeJSON(proto.ChunkAck{
		BatchID: batchID, FileID: fileID, ChunkIndex: index, OK: ok,
	})
	_ = c.writeSignal(sess, proto.MsgChunkAck, ack)
}

func (c *Coordinator) mergeFile(sess *Session, f proto.FileMetaV2, fileID string) {
	defer c.endMerge(sess, fileID)
	sess.state = proto.StateFileMerge
	st, ok := c.chunkStore.GetFile(sess.batch.init.BatchID, f.FileID)
	if !ok {
		logx.WarnKey("TRANSFER", "log.transfer.merge_no_state", map[string]any{"FileID": fileID})
		return
	}
	finalPath := st.FinalPath
	tmpPath := finalPath + ".merging"
	_ = os.MkdirAll(filepath.Dir(finalPath), 0o755)
	out, err := os.Create(tmpPath)
	if err != nil {
		logx.WarnKey("TRANSFER", "log.transfer.merge_create_err", map[string]any{"Error": err.Error()})
		return
	}
	for i := 0; i < f.ChunkCount; i++ {
		part := c.chunkStore.PartPath(sess.batch.init.BatchID, f.FileID, i)
		in, e := os.Open(part)
		if e != nil {
			out.Close()
			_ = os.Remove(tmpPath)
			_ = c.chunkStore.ClearChunks(sess.batch.init.BatchID, f.FileID, f.ChunkCount)
			logx.WarnKey("TRANSFER", "log.transfer.merge_part_missing", map[string]any{
				"FileID": fileID, "Index": i, "Error": e.Error(),
			})
			return
		}
		_, _ = io.Copy(out, in)
		in.Close()
	}
	out.Close()

	gotHash, err := proto.FileSHA256Hex(tmpPath)
	if err != nil || gotHash != f.SHA256 {
		_ = os.Remove(tmpPath)
		_ = c.chunkStore.ClearChunks(sess.batch.init.BatchID, f.FileID, f.ChunkCount)
		c.resetFileChunkTracker(sess, fileID, f.ChunkCount)
		logx.WarnKey("TRANSFER", "log.transfer.merge_hash_mismatch", map[string]any{
			"FileID": fileID, "Want": f.SHA256, "Got": gotHash, "Error": fmt.Sprintf("%v", err),
		})
		return
	}
	// 覆盖写入：先删旧文件再改名，避免 Windows 上 Rename 到已存在路径失败
	_ = os.Remove(finalPath)
	if err := os.Rename(tmpPath, finalPath); err != nil {
		_ = os.Remove(tmpPath)
		logx.WarnKey("TRANSFER", "log.transfer.merge_rename_err", map[string]any{
			"FileID": fileID, "Error": err.Error(),
		})
		return
	}
	st.Completed = true
	_ = c.chunkStore.SaveFile(st)
	c.index.Add(f.SHA256, finalPath, f.Size)
	// 合并落盘成功后立即清掉该文件分片，避免 .parts 堆积占空间
	_ = c.chunkStore.ClearChunks(sess.batch.init.BatchID, f.FileID, f.ChunkCount)

	sess.batch.completed++
	msg, _ := proto.EncodeJSON(proto.FileCompleteMsg{
		BatchID: sess.batch.init.BatchID, FileID: f.FileID,
		FileName: f.Name, SavedPath: finalPath, Size: f.Size,
		Index: sess.batch.completed, Total: len(sess.batch.files),
	})
	_ = c.writeSignal(sess, proto.MsgFileComplete, msg)
	c.emitProgress(sess, f.Name)

	if sess.batch.completed >= len(sess.batch.files) {
		c.finishBatch(sess, nil)
	} else {
		sess.state = proto.StateTransferRunning
	}
}

func (c *Coordinator) finishBatch(sess *Session, failed []string) {
	sess.state = proto.StateBatchSuccess
	if len(failed) > 0 {
		sess.state = proto.StateBatchPartial
	}
	skip := 0
	for range sess.batch.skip {
		skip++
	}
	summary := proto.BatchCompleteMsg{
		BatchID:      sess.batch.init.BatchID,
		SuccessCount: sess.batch.completed - skip,
		SkipCount:    skip,
		FailCount:    len(failed),
		TotalBytes:   sess.batch.doneBytes,
		DurationMs:   time.Since(sess.batch.started).Milliseconds(),
		FailedFileIDs: failed,
	}
	payload, _ := proto.EncodeJSON(summary)
	_ = c.writeSignal(sess, proto.MsgBatchComplete, payload)
	c.emit(UIEvent{Kind: "transfer_complete", Summary: summary, Progress: proto.BatchProgress{Progress: 1}})
	// 整批结束后只清已合并分片；未合并保留以便续传
	if sess.batch != nil && sess.batch.init.BatchID != "" {
		c.chunkStore.CleanupBatchMergedOnly(sess.batch.init.BatchID)
	}
}

func (c *Coordinator) emitProgress(sess *Session, fileName string) {
	if sess.batch == nil {
		return
	}
	total := sess.batch.totalBytes
	if total <= 0 {
		total = 1
	}
	sess.batch.mu.Lock()
	done := sess.batch.doneBytes
	filesTotal := len(sess.batch.files)
	batchID := sess.batch.init.BatchID
	sess.batch.mu.Unlock()
	filesCompleted := sess.batch.filesReceivedCount()
	if done > total {
		done = total
	}
	p := proto.BatchProgress{
		BatchID:          batchID,
		TransferredBytes: done,
		TotalBytes:       total,
		Progress:         float64(done) / float64(total),
		FilesCompleted:   filesCompleted,
		FilesTotal:       filesTotal,
		CurrentFileName:  fileName,
	}

	now := time.Now()
	if sess.lastMobileProgress.IsZero() || now.Sub(sess.lastMobileProgress) >= 100*time.Millisecond {
		sess.lastMobileProgress = now
		c.pushProgressToMobile(sess, p)
	}

	if !sess.lastUIProgress.IsZero() && now.Sub(sess.lastUIProgress) < 250*time.Millisecond {
		return
	}
	sess.lastUIProgress = now
	c.emit(UIEvent{Kind: "transfer_progress", Progress: p})
}

// isLocalEmptyProbe 识别本机探活空连接（Dial 后立刻 Close，无协议帧）
func isLocalEmptyProbe(remote string, err error) bool {
	if err == nil {
		return false
	}
	if !errors.Is(err, io.EOF) && !strings.Contains(err.Error(), "EOF") {
		return false
	}
	host, _, splitErr := net.SplitHostPort(remote)
	if splitErr != nil {
		host = remote
	}
	return host == "127.0.0.1" || host == "::1" || host == "localhost"
}

func remoteIPFromAddr(remote string) string {
	host, _, err := net.SplitHostPort(remote)
	if err != nil {
		return remote
	}
	return host
}

func (c *Coordinator) heartbeatLoop(ctx context.Context) {
	ticker := time.NewTicker(time.Duration(proto.HeartbeatInterval) * time.Second)
	defer ticker.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-ticker.C:
			c.mu.Lock()
			now := time.Now()
			for token, sess := range c.sessions {
				if sess.batchInitBusy {
					continue
				}
				if now.Sub(sess.lastBeat) > proto.HeartbeatTimeout*time.Second {
					_ = sess.conn.Close()
					delete(c.sessions, token)
				}
			}
			c.mu.Unlock()
		}
	}
}
