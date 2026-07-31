package protocol

import (
	"crypto/sha256"
	"encoding/hex"
	"io"
	"os"
)

const (
	// LargeFileThreshold 超过 48MB 使用采样哈希
	LargeFileThreshold = 48 * 1024 * 1024
	// HashSampleSize 每段采样 8MB
	HashSampleSize = 8 * 1024 * 1024
)

// SampleOffsets 大文件五段起始偏移
func SampleOffsets(fileSize int64) []int64 {
	if fileSize <= 0 {
		return []int64{0}
	}
	end := fileSize - HashSampleSize
	if end < 0 {
		end = 0
	}
	return []int64{
		0,
		end,
		fileSize / 4,
		fileSize / 2,
		fileSize * 3 / 4,
	}
}

// FileSHA256Hex 计算文件 SHA256（小文件全量，大文件五段采样）
func FileSHA256Hex(path string) (string, error) {
	info, err := os.Stat(path)
	if err != nil {
		return "", err
	}
	return FileSHA256HexWithSize(path, info.Size())
}

// FileSHA256HexWithSize 已知文件大小时的 SHA256
func FileSHA256HexWithSize(path string, size int64) (string, error) {
	if size <= LargeFileThreshold {
		return fullFileSHA256Hex(path)
	}
	return sampledFileSHA256Hex(path, size)
}

func fullFileSHA256Hex(path string) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()
	h := sha256.New()
	if _, err := io.Copy(h, f); err != nil {
		return "", err
	}
	return hex.EncodeToString(h.Sum(nil)), nil
}

func sampledFileSHA256Hex(path string, size int64) (string, error) {
	f, err := os.Open(path)
	if err != nil {
		return "", err
	}
	defer f.Close()

	offsets := SampleOffsets(size)
	partDigests := make([][]byte, 0, len(offsets))
	buf := make([]byte, HashSampleSize)

	for _, offset := range offsets {
		start := offset
		if start < 0 {
			start = 0
		}
		if start >= size {
			continue
		}
		readLen := int64(HashSampleSize)
		if start+readLen > size {
			readLen = size - start
		}
		if _, err := f.Seek(start, io.SeekStart); err != nil {
			return "", err
		}
		if _, err := io.ReadFull(f, buf[:readLen]); err != nil {
			return "", err
		}
		sum := sha256.Sum256(buf[:readLen])
		partDigests = append(partDigests, sum[:])
	}

	combined := make([]byte, 0, len(partDigests)*sha256.Size)
	for _, d := range partDigests {
		combined = append(combined, d...)
	}
	final := sha256.Sum256(combined)
	return hex.EncodeToString(final[:]), nil
}
