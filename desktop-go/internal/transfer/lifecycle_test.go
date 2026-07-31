package transfer

import (
	"context"
	"crypto/sha256"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"net"
	"os"
	"path/filepath"
	"testing"
	"time"

	"github.com/photomate/desktop-go/internal/archive"
	"github.com/photomate/desktop-go/internal/store"
	"github.com/photomate/desktop-go/internal/syncindex"
	proto "github.com/photomate/protocol-go"
)

// 模拟手机端 v2 批量传图全生命周期（信令 + 数据双通道）

func TestV2BatchTransferLifecycle(t *testing.T) {
	coord, root, sigPort, dataPort := startTestCoordinator(t)
	defer coord.Stop()
	defer os.RemoveAll(root)

	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()

	// --- 场景 1：新文件完整传输 ---
	fileID := "photo-001"
	batchID := "batch-life-001"
	payload := []byte("photomate-v2-lifecycle-test-image-bytes")
	fileHash := sha256Hex(payload)

	sigConn := dialSignalPort(t, sigPort)
	token := handshake(t, sigConn, "life-handshake-1")
	inbox := startSignalInbox(t, sigConn)

	writeBatchInit(t, sigConn, batchID, []proto.FileMetaV2{
		{
			FileID: fileID, Name: "test.jpg", Size: int64(len(payload)),
			MimeType: "image/jpeg", SHA256: fileHash,
			ChunkSize: proto.ImageChunkSize, ChunkCount: 1,
		},
	})
	ack := waitBatchInitAck(t, inbox)
	if len(ack.SkipFileIDs) != 0 {
		t.Fatalf("expected no skip, got %v", ack.SkipFileIDs)
	}

	dataConn := dialDataPort(t, dataPort, token)
	sendDataChunk(t, dataConn, batchID, fileID, 0, payload)

	waitChunkAck(t, inbox, fileID, 0)
	waitFileComplete(t, inbox, fileID)
	summary := waitBatchComplete(t, inbox)

	if summary.SuccessCount+summary.SkipCount < 1 {
		t.Fatalf("batch complete unexpected: %+v", summary)
	}

	found := false
	_ = filepath.Walk(root, func(path string, info os.FileInfo, err error) error {
		if err == nil && !info.IsDir() && filepath.Base(path) == "test.jpg" {
			found = true
		}
		return nil
	})
	if !found {
		t.Fatalf("saved file test.jpg not found under %s", root)
	}

	sigConn.Close()
	dataConn.Close()
	_ = ctx

	// --- 场景 2：全部秒传（skip all）---
	sigConn2 := dialSignalPort(t, sigPort)
	_ = handshake(t, sigConn2, "life-handshake-2")
	inbox2 := startSignalInbox(t, sigConn2)

	writeBatchInit(t, sigConn2, "batch-life-skip", []proto.FileMetaV2{
		{
			FileID: fileID, Name: "test.jpg", Size: int64(len(payload)),
			MimeType: "image/jpeg", SHA256: fileHash,
			ChunkSize: proto.ImageChunkSize, ChunkCount: 1,
		},
	})
	ack2 := waitBatchInitAck(t, inbox2)
	if len(ack2.SkipFileIDs) != 1 {
		t.Fatalf("expected skip 1 file, got %v", ack2.SkipFileIDs)
	}

	summary2 := waitBatchComplete(t, inbox2)
	if summary2.SkipCount != 1 {
		t.Fatalf("expected skipCount=1, got %+v", summary2)
	}
	sigConn2.Close()

	// --- 场景 3：信令通道传分片（数据口不可用时的回退）---
	sigConn3 := dialSignalPort(t, sigPort)
	_ = handshake(t, sigConn3, "life-handshake-3")
	inbox3 := startSignalInbox(t, sigConn3)

	fileID3 := "photo-signal-mode"
	payload3 := []byte("signal-channel-chunk-payload")
	hash3 := sha256Hex(payload3)

	writeBatchInit(t, sigConn3, "batch-life-signal", []proto.FileMetaV2{
		{
			FileID: fileID3, Name: "signal.jpg", Size: int64(len(payload3)),
			MimeType: "image/jpeg", SHA256: hash3,
			ChunkSize: proto.ImageChunkSize, ChunkCount: 1,
		},
	})
	ack3 := waitBatchInitAck(t, inbox3)
	if len(ack3.SkipFileIDs) != 0 {
		t.Fatalf("signal mode: unexpected skip %v", ack3.SkipFileIDs)
	}

	sendSignalDataChunk(t, sigConn3, "batch-life-signal", fileID3, 0, payload3)
	waitChunkAck(t, inbox3, fileID3, 0)
	waitFileComplete(t, inbox3, fileID3)
	waitBatchComplete(t, inbox3)
	sigConn3.Close()

	_ = coord
}

func startTestCoordinator(t *testing.T) (*Coordinator, string, int, int) {
	t.Helper()
	root, err := os.MkdirTemp("", "photomate-life-*")
	if err != nil {
		t.Fatal(err)
	}
	arch := archive.New(root)
	idx := syncindex.New(root)
	cs, err := store.Open(root)
	if err != nil {
		t.Fatal(err)
	}
	c := NewCoordinator(arch, idx, cs, "test-pc", "TestPC")
	c.signalPort = freeTCPPort(t)
	c.dataPort = freeTCPPort(t)
	if err := c.Start(context.Background()); err != nil {
		t.Fatal(err)
	}
	return c, root, c.signalPort, c.dataPort
}

func freeTCPPort(t *testing.T) int {
	t.Helper()
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	port := ln.Addr().(*net.TCPAddr).Port
	_ = ln.Close()
	return port
}

func dialSignalPort(t *testing.T, port int) net.Conn {
	t.Helper()
	c, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	return c
}

func dialDataPort(t *testing.T, port int, token string) net.Conn {
	t.Helper()
	c, err := net.DialTimeout("tcp", fmt.Sprintf("127.0.0.1:%d", port), 3*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	body, _ := json.Marshal(map[string]string{"sessionToken": token})
	if err := proto.WriteFrame(c, proto.MsgHandshakeReq, body); err != nil {
		t.Fatal(err)
	}
	return c
}

func handshake(t *testing.T, c net.Conn, sessionID string) string {
	t.Helper()
	req, _ := proto.EncodeJSON(proto.HandshakeReq{
		ProtocolVersion: proto.ProtocolVersion,
		DeviceID:        "test-phone", DeviceName: "TestPhone",
		Platform: "android", SessionID: sessionID,
		NetworkType: proto.NetWiFi,
	})
	if err := proto.WriteFrame(c, proto.MsgHandshakeReq, req); err != nil {
		t.Fatal(err)
	}
	frame, err := proto.ReadFrame(c)
	if err != nil {
		t.Fatal(err)
	}
	if frame.Type != proto.MsgHandshakeRsp {
		t.Fatalf("expected handshake rsp, got 0x%04x", frame.Type)
	}
	rsp, err := proto.DecodeJSON[proto.HandshakeRsp](frame.Payload)
	if err != nil || rsp.SessionToken == "" {
		t.Fatalf("bad handshake rsp: %v", err)
	}
	return rsp.SessionToken
}

func writeBatchInit(t *testing.T, c net.Conn, batchID string, files []proto.FileMetaV2) {
	t.Helper()
	var total int64
	for _, f := range files {
		total += f.Size
	}
	init := proto.BatchInit{
		BatchID: batchID, FileCount: len(files), TotalBytes: total,
		Overwrite: false, Files: files,
	}
	body, _ := proto.EncodeJSON(init)
	if err := proto.WriteFrame(c, proto.MsgBatchInit, body); err != nil {
		t.Fatal(err)
	}
}

func waitBatchInitAck(t *testing.T, in *signalInbox) proto.BatchInitAck {
	t.Helper()
	f := waitFrame(t, in, proto.MsgBatchInitAck, 10*time.Second)
	ack, err := proto.DecodeJSON[proto.BatchInitAck](f.Payload)
	if err != nil {
		t.Fatal(err)
	}
	if !ack.Accepted {
		t.Fatalf("batch not accepted: %s", ack.Reason)
	}
	return ack
}

type signalInbox struct {
	ch chan proto.Frame
}

func startSignalInbox(t *testing.T, c net.Conn) *signalInbox {
	t.Helper()
	in := &signalInbox{ch: make(chan proto.Frame, 32)}
	go func() {
		for {
			frame, err := proto.ReadFrame(c)
			if err != nil {
				return
			}
			in.ch <- frame
		}
	}()
	return in
}

func waitFrame(t *testing.T, in *signalInbox, typ proto.MessageType, timeout time.Duration) proto.Frame {
	t.Helper()
	deadline := time.After(timeout)
	for {
		select {
		case f := <-in.ch:
			switch f.Type {
			case typ:
				return f
			case proto.MsgProgress, proto.MsgHeartbeatAck:
				continue
			default:
				t.Logf("skip frame 0x%04x while waiting 0x%04x", f.Type, typ)
			}
		case <-deadline:
			t.Fatalf("timeout waiting frame 0x%04x", typ)
		}
	}
}

func waitChunkAck(t *testing.T, in *signalInbox, fileID string, idx int) {
	t.Helper()
	f := waitFrame(t, in, proto.MsgChunkAck, 10*time.Second)
	ack, err := proto.DecodeJSON[proto.ChunkAck](f.Payload)
	if err != nil {
		t.Fatal(err)
	}
	if ack.FileID != fileID || ack.ChunkIndex != idx || !ack.OK {
		t.Fatalf("bad chunk ack: %+v", ack)
	}
}

func waitFileComplete(t *testing.T, in *signalInbox, fileID string) {
	t.Helper()
	f := waitFrame(t, in, proto.MsgFileComplete, 15*time.Second)
	msg, err := proto.DecodeJSON[proto.FileCompleteMsg](f.Payload)
	if err != nil || msg.FileID != fileID {
		t.Fatalf("bad file complete: %+v err=%v", msg, err)
	}
}

func waitBatchComplete(t *testing.T, in *signalInbox) proto.BatchCompleteMsg {
	t.Helper()
	f := waitFrame(t, in, proto.MsgBatchComplete, 15*time.Second)
	summary, err := proto.DecodeJSON[proto.BatchCompleteMsg](f.Payload)
	if err != nil {
		t.Fatal(err)
	}
	return summary
}

func sendDataChunk(t *testing.T, c net.Conn, batchID, fileID string, idx int, data []byte) {
	t.Helper()
	sum := sha256.Sum256(data)
	var h proto.DataChunkHeader
	h.BatchID = proto.IDToBytes(batchID)
	h.FileID = proto.IDToBytes(fileID)
	h.ChunkIndex = uint32(idx)
	copy(h.Hash[:], sum[:])
	payload := proto.BuildDataChunkPayload(h, data)
	if err := proto.WriteFrame(c, proto.MsgDataChunk, payload); err != nil {
		t.Fatal(err)
	}
}

func sendSignalDataChunk(t *testing.T, c net.Conn, batchID, fileID string, idx int, data []byte) {
	t.Helper()
	sum := sha256.Sum256(data)
	var h proto.DataChunkHeader
	h.BatchID = proto.IDToBytes(batchID)
	h.FileID = proto.IDToBytes(fileID)
	h.ChunkIndex = uint32(idx)
	copy(h.Hash[:], sum[:])
	payload := proto.BuildDataChunkPayload(h, data)
	if err := proto.WriteFrame(c, proto.MsgDataChunk, payload); err != nil {
		t.Fatal(err)
	}
}

func sha256Hex(data []byte) string {
	sum := sha256.Sum256(data)
	return hex.EncodeToString(sum[:])
}
