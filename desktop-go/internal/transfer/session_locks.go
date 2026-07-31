package transfer

import (
	"sync"

	proto "github.com/photomate/protocol-go"
)

// signalHub 信令写锁 + 分片合并防重
type sessionLocks struct {
	writeMu    sync.Mutex
	merging    sync.Map // fileID -> bool
	dataConns  int
}

func (c *Coordinator) getSession(token string) *Session {
	c.mu.Lock()
	defer c.mu.Unlock()
	return c.sessions[token]
}

func (c *Coordinator) writeSignal(sess *Session, typ proto.MessageType, payload []byte) error {
	if sess.locks == nil {
		sess.locks = &sessionLocks{}
	}
	sess.locks.writeMu.Lock()
	defer sess.locks.writeMu.Unlock()
	return proto.WriteFrame(sess.conn, typ, payload)
}

func (c *Coordinator) tryBeginMerge(sess *Session, fileID string) bool {
	if sess.locks == nil {
		sess.locks = &sessionLocks{}
	}
	_, loaded := sess.locks.merging.LoadOrStore(fileID, true)
	return !loaded
}

func (c *Coordinator) endMerge(sess *Session, fileID string) {
	if sess.locks != nil {
		sess.locks.merging.Delete(fileID)
	}
}

func (c *Coordinator) pushProgressToMobile(sess *Session, p proto.BatchProgress) {
	payload, err := proto.EncodeJSON(p)
	if err != nil {
		return
	}
	_ = c.writeSignal(sess, proto.MsgProgress, payload)
}
