package protocol

import (
	"crypto/sha256"
	"encoding/hex"
	"math/rand"
	"os"
	"path/filepath"
	"testing"
)

func TestFileSHA256HexSmall(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "small.bin")
	data := make([]byte, 1024)
	for i := range data {
		data[i] = byte(i % 256)
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
	sum := sha256.Sum256(data)
	want := hex.EncodeToString(sum[:])
	got, err := FileSHA256Hex(path)
	if err != nil {
		t.Fatal(err)
	}
	if got != want {
		t.Fatalf("got %s want %s", got, want)
	}
}

func TestFileSHA256HexLargeSampled(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "large.bin")
	size := LargeFileThreshold + 1024
	data := make([]byte, size)
	rng := rand.New(rand.NewSource(42))
	for i := range data {
		data[i] = byte(rng.Intn(256))
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
	got, err := FileSHA256Hex(path)
	if err != nil {
		t.Fatal(err)
	}
	full := sha256.Sum256(data)
	if got == hex.EncodeToString(full[:]) {
		t.Fatal("large file should not use full hash")
	}
	got2, err := FileSHA256Hex(path)
	if err != nil || got2 != got {
		t.Fatalf("hash not deterministic: %s vs %s", got, got2)
	}
}

func TestSampleOffsets(t *testing.T) {
	size := int64(100 * 1024 * 1024)
	off := SampleOffsets(size)
	if len(off) != 5 || off[0] != 0 || off[1] != size-HashSampleSize {
		t.Fatalf("unexpected offsets: %v", off)
	}
}

// 与 packages/protocol/test/file_hash_test.dart 相同字节序列
func TestCrossPlatformDeterministicLarge(t *testing.T) {
	dir := t.TempDir()
	path := filepath.Join(dir, "cross.bin")
	size := LargeFileThreshold + 1024
	data := make([]byte, size)
	for i := range data {
		data[i] = byte(i*7 + 42)
	}
	if err := os.WriteFile(path, data, 0o644); err != nil {
		t.Fatal(err)
	}
	got, err := FileSHA256Hex(path)
	if err != nil {
		t.Fatal(err)
	}
	const golden = "76173053327e9d15e647c22346e3405d00be95138dc1f3ec6ea7fab55501a2aa"
	if got != golden {
		t.Fatalf("cross-platform hash mismatch\ngot:  %s\nwant: %s", got, golden)
	}
}
