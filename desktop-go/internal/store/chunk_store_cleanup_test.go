package store

import (
	"os"
	"path/filepath"
	"testing"
	"time"
)

func TestCleanupStalePartsKeepsUnmerged(t *testing.T) {
	root := t.TempDir()
	cs, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()

	batchID := "batch-keep"
	fileID := "file-1"
	final := filepath.Join(root, "out.jpg")
	st := FileState{
		BatchID: batchID, FileID: fileID, FileName: "out.jpg",
		Size: 3, FinalPath: final, ChunkCount: 1, Completed: false,
	}
	if err := cs.SaveFile(st); err != nil {
		t.Fatal(err)
	}
	part := cs.PartPath(batchID, fileID, 0)
	if err := os.WriteFile(part, []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}

	if n := cs.CleanupStaleParts(); n != 0 {
		t.Fatalf("should keep unmerged parts, removed=%d", n)
	}
	if _, err := os.Stat(part); err != nil {
		t.Fatalf("unmerged part should remain: %v", err)
	}
}

func TestCleanupStalePartsRemovesMerged(t *testing.T) {
	root := t.TempDir()
	cs, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()

	batchID := "batch-done"
	fileID := "file-2"
	final := filepath.Join(root, "done.jpg")
	if err := os.WriteFile(final, []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}
	st := FileState{
		BatchID: batchID, FileID: fileID, FileName: "done.jpg",
		Size: 3, FinalPath: final, ChunkCount: 1, Completed: true,
	}
	if err := cs.SaveFile(st); err != nil {
		t.Fatal(err)
	}
	part := cs.PartPath(batchID, fileID, 0)
	if err := os.WriteFile(part, []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}

	if n := cs.CleanupStaleParts(); n != 1 {
		t.Fatalf("want removed=1, got %d", n)
	}
	if _, err := os.Stat(part); !os.IsNotExist(err) {
		t.Fatal("merged part should be removed")
	}
}

func TestCleanupStalePartsKeepsRecentUnknownOrphans(t *testing.T) {
	root := t.TempDir()
	cs, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()

	orphan := filepath.Join(root, ".parts", "orphan-batch", "orphan-file", "000000.part")
	if err := os.MkdirAll(filepath.Dir(orphan), 0o755); err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(orphan, []byte("x"), 0o644); err != nil {
		t.Fatal(err)
	}

	if n := cs.CleanupStaleParts(); n != 0 {
		t.Fatalf("recent unknown orphans must be kept, removed=%d", n)
	}
	if _, err := os.Stat(orphan); err != nil {
		t.Fatalf("orphan part should remain: %v", err)
	}
}

func TestCleanupStalePartsRemovesOldUnmerged(t *testing.T) {
	root := t.TempDir()
	cs, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()

	batchID := "batch-old"
	fileID := "file-old"
	final := filepath.Join(root, "old.jpg")
	st := FileState{
		BatchID: batchID, FileID: fileID, FileName: "old.jpg",
		Size: 3, FinalPath: final, ChunkCount: 1, Completed: false,
	}
	if err := cs.SaveFile(st); err != nil {
		t.Fatal(err)
	}
	part := cs.PartPath(batchID, fileID, 0)
	if err := os.WriteFile(part, []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}
	partDir := filepath.Dir(part)
	old := time.Now().Add(-4 * 24 * time.Hour)
	if err := os.Chtimes(part, old, old); err != nil {
		t.Fatal(err)
	}
	if err := os.Chtimes(partDir, old, old); err != nil {
		t.Fatal(err)
	}

	if n := cs.CleanupStaleParts(); n != 1 {
		t.Fatalf("want remove stale unmerged, got %d", n)
	}
	if _, err := os.Stat(part); !os.IsNotExist(err) {
		t.Fatal("stale unmerged part should be removed")
	}
}

func TestCleanupBatchMergedOnlyKeepsUnmerged(t *testing.T) {
	root := t.TempDir()
	cs, err := Open(root)
	if err != nil {
		t.Fatal(err)
	}
	defer cs.Close()

	batchID := "batch-mix"
	finalDone := filepath.Join(root, "done.jpg")
	if err := os.WriteFile(finalDone, []byte("abc"), 0o644); err != nil {
		t.Fatal(err)
	}
	done := FileState{
		BatchID: batchID, FileID: "done", FileName: "done.jpg",
		Size: 3, FinalPath: finalDone, ChunkCount: 1, Completed: true,
	}
	pending := FileState{
		BatchID: batchID, FileID: "pending", FileName: "pending.jpg",
		Size: 3, FinalPath: filepath.Join(root, "pending.jpg"), ChunkCount: 1, Completed: false,
	}
	if err := cs.SaveFiles([]FileState{done, pending}); err != nil {
		t.Fatal(err)
	}
	donePart := cs.PartPath(batchID, "done", 0)
	pendingPart := cs.PartPath(batchID, "pending", 0)
	_ = os.WriteFile(donePart, []byte("abc"), 0o644)
	_ = os.WriteFile(pendingPart, []byte("abc"), 0o644)

	if n := cs.CleanupBatchMergedOnly(batchID); n != 1 {
		t.Fatalf("want removed=1 (merged only), got %d", n)
	}
	if _, err := os.Stat(donePart); !os.IsNotExist(err) {
		t.Fatal("merged should be removed")
	}
	if _, err := os.Stat(pendingPart); err != nil {
		t.Fatalf("unmerged must remain: %v", err)
	}
}
