package syncindex

import (
	"os"
	"path/filepath"
	"testing"
)

func TestHasHashKeepsMissingByDefault(t *testing.T) {
	root := t.TempDir()
	alive := filepath.Join(root, "ok.jpg")
	if err := os.WriteFile(alive, []byte("hello-world-photo"), 0o644); err != nil {
		t.Fatal(err)
	}

	s := New(root)
	s.Add("hash-alive", alive, int64(len("hello-world-photo")))
	s.Add("hash-gone", filepath.Join(root, "deleted.jpg"), 100)

	if !s.HasHash("hash-alive", int64(len("hello-world-photo"))) {
		t.Fatal("alive file should hit")
	}
	if !s.HasHash("hash-gone", 100) {
		t.Fatal("missing file should still hit when keepMissingInIndex=true")
	}

	r := s.Reconcile()
	if r.Removed != 0 {
		t.Fatalf("removed=%d want 0", r.Removed)
	}
	if !s.HasHash("hash-gone", 100) {
		t.Fatal("reconcile must keep missing entry by default")
	}
}

func TestReconcileRemovesWhenReTransferEnabled(t *testing.T) {
	root := t.TempDir()
	alive := filepath.Join(root, "ok.jpg")
	if err := os.WriteFile(alive, []byte("hello-world-photo"), 0o644); err != nil {
		t.Fatal(err)
	}

	s := New(root)
	s.SetKeepMissingInIndex(false)
	s.Add("hash-alive", alive, int64(len("hello-world-photo")))
	s.Add("hash-gone", filepath.Join(root, "deleted.jpg"), 100)

	if s.HasHash("hash-gone", 100) {
		t.Fatal("missing file must not hit HasHash when re-transfer enabled")
	}

	s.Add("hash-gone", filepath.Join(root, "deleted.jpg"), 100)
	r := s.Reconcile()
	if r.Removed != 1 {
		t.Fatalf("removed=%d want 1 (total=%d kept=%d)", r.Removed, r.Total, r.Kept)
	}
	if r.Epoch <= 0 {
		t.Fatal("epoch should be set")
	}
	if s.HasHash("hash-gone", 100) {
		t.Fatal("reconcile should drop missing")
	}
	if !s.HasHash("hash-alive", int64(len("hello-world-photo"))) {
		t.Fatal("alive should remain")
	}
}
