package transfer

import (
	proto "github.com/photomate/protocol-go"
)

// fileChunkTracker 内存分片位图，避免热路径反复扫描 BoltDB。
type fileChunkTracker struct {
	chunkCount    int
	receivedCount int
	received      map[uint32]struct{}
}

func newFileChunkTracker(chunkCount int) *fileChunkTracker {
	return &fileChunkTracker{
		chunkCount: chunkCount,
		received:   make(map[uint32]struct{}, chunkCount),
	}
}

func (t *fileChunkTracker) markReceived(index uint32) int64 {
	if _, ok := t.received[index]; ok {
		return 0
	}
	t.received[index] = struct{}{}
	t.receivedCount++
	return 1
}

func (t *fileChunkTracker) has(index uint32) bool {
	_, ok := t.received[index]
	return ok
}

func (t *fileChunkTracker) complete() bool {
	return t.receivedCount >= t.chunkCount
}

func initChunkTrackers(
	batch *BatchContext,
	batchID string,
	files []proto.FileMetaV2,
	loadExisting func(batchID, fileID string, chunkCount int) map[int]bool,
) {
	batch.mu.Lock()
	defer batch.mu.Unlock()

	batch.chunkTrack = make(map[string]*fileChunkTracker, len(files))
	for _, f := range files {
		if batch.skip[f.FileID] {
			continue
		}
		tr := newFileChunkTracker(f.ChunkCount)
		if loadExisting != nil {
			existing := loadExisting(batchID, f.FileID, f.ChunkCount)
			for i := 0; i < f.ChunkCount; i++ {
				if existing[i] {
					tr.markReceived(uint32(i))
				}
			}
		}
		if tr.receivedCount > 0 {
			batch.doneBytes += estimateFileDoneBytes(f, tr.receivedCount)
		}
		batch.chunkTrack[f.FileID] = tr
	}
}

func estimateFileDoneBytes(f proto.FileMetaV2, receivedCount int) int64 {
	if receivedCount <= 0 {
		return 0
	}
	if receivedCount >= f.ChunkCount {
		return f.Size
	}
	return int64(receivedCount) * int64(f.ChunkSize)
}

// recordChunk 登记新分片并返回是否文件已收齐。
func (b *BatchContext) recordChunk(fileID string, index uint32, chunkBytes int) (fileComplete bool) {
	b.mu.Lock()
	defer b.mu.Unlock()

	tr := b.chunkTrack[fileID]
	if tr == nil || tr.has(index) {
		return tr != nil && tr.complete()
	}
	tr.markReceived(index)
	b.doneBytes += int64(chunkBytes)
	if b.totalBytes > 0 && b.doneBytes > b.totalBytes {
		b.doneBytes = b.totalBytes
	}
	return tr.complete()
}

func (b *BatchContext) chunkAlreadyReceived(fileID string, index uint32) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	tr := b.chunkTrack[fileID]
	return tr != nil && tr.has(index)
}

func (b *BatchContext) fileIsComplete(fileID string) bool {
	b.mu.Lock()
	defer b.mu.Unlock()
	tr := b.chunkTrack[fileID]
	return tr != nil && tr.complete()
}

func (c *Coordinator) resetFileChunkTracker(sess *Session, fileID string, chunkCount int) {
	if sess == nil || sess.batch == nil {
		return
	}
	sess.batch.mu.Lock()
	defer sess.batch.mu.Unlock()
	sess.batch.chunkTrack[fileID] = newFileChunkTracker(chunkCount)
}

// filesReceivedCount 已秒传 + 分片收齐的文件数（含尚未合并落盘），供进度展示。
func (b *BatchContext) filesReceivedCount() int {
	b.mu.Lock()
	defer b.mu.Unlock()
	n := len(b.skip)
	for id, tr := range b.chunkTrack {
		if b.skip[id] {
			continue
		}
		if tr != nil && tr.complete() {
			n++
		}
	}
	if b.completed > n {
		return b.completed
	}
	return n
}
