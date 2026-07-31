package transfer

import (
	"testing"

	proto "github.com/photomate/protocol-go"
)

func TestFileChunkTrackerIncremental(t *testing.T) {
	tr := newFileChunkTracker(3)
	if tr.markReceived(0) != 1 {
		t.Fatal("first mark")
	}
	if tr.markReceived(0) != 0 {
		t.Fatal("duplicate mark")
	}
	if tr.markReceived(1) != 1 {
		t.Fatal("second mark")
	}
	if tr.complete() {
		t.Fatal("not complete yet")
	}
	tr.markReceived(2)
	if !tr.complete() {
		t.Fatal("should be complete")
	}
}

func TestBatchRecordChunkDoneBytes(t *testing.T) {
	batch := &BatchContext{
		totalBytes: 1000,
		chunkTrack: map[string]*fileChunkTracker{
			"f1": newFileChunkTracker(2),
		},
	}
	if batch.recordChunk("f1", 0, 400) {
		t.Fatal("should not be complete after first chunk")
	}
	if batch.doneBytes != 400 {
		t.Fatalf("doneBytes=%d", batch.doneBytes)
	}
	if !batch.recordChunk("f1", 1, 350) {
		t.Fatal("should complete")
	}
	if batch.doneBytes != 750 {
		t.Fatalf("doneBytes=%d", batch.doneBytes)
	}
}

func TestBatchFilesReceivedCount(t *testing.T) {
	batch := &BatchContext{
		skip: map[string]bool{"s1": true},
		chunkTrack: map[string]*fileChunkTracker{
			"f1": newFileChunkTracker(2),
			"f2": newFileChunkTracker(1),
		},
	}
	batch.chunkTrack["f1"].markReceived(0)
	if batch.filesReceivedCount() != 1 {
		t.Fatalf("want 1 (skip only), got %d", batch.filesReceivedCount())
	}
	batch.chunkTrack["f1"].markReceived(1)
	if batch.filesReceivedCount() != 2 {
		t.Fatalf("want 2 (skip+f1), got %d", batch.filesReceivedCount())
	}
	batch.chunkTrack["f2"].markReceived(0)
	batch.completed = 3
	if batch.filesReceivedCount() != 3 {
		t.Fatalf("want 3, got %d", batch.filesReceivedCount())
	}
}

func TestInitChunkTrackersResume(t *testing.T) {
	batch := &BatchContext{
		skip:       map[string]bool{},
		totalBytes: 1000,
		files: map[string]proto.FileMetaV2{
			"f1": {FileID: "f1", Size: 500, ChunkSize: 100, ChunkCount: 5},
		},
	}
	initChunkTrackers(batch, "b1", []proto.FileMetaV2{batch.files["f1"]}, func(batchID, fileID string, chunkCount int) map[int]bool {
		return map[int]bool{0: true, 1: true}
	})
	if batch.doneBytes != 200 {
		t.Fatalf("resume doneBytes=%d want 200", batch.doneBytes)
	}
	tr := batch.chunkTrack["f1"]
	if tr.receivedCount != 2 {
		t.Fatalf("receivedCount=%d", tr.receivedCount)
	}
}
