package protocol

import (
	"crypto/sha256"
	"encoding/hex"
)

// IDToBytes 将任意字符串 ID 映射为固定 16 字节（用于数据通道帧）
func IDToBytes(id string) [UUIDSize]byte {
	sum := sha256.Sum256([]byte(id))
	var out [UUIDSize]byte
	copy(out[:], sum[:UUIDSize])
	return out
}

func IDFromBytes(b [UUIDSize]byte) string {
	return hex.EncodeToString(b[:])
}

func IDBytesMatch(id string, raw [UUIDSize]byte) bool {
	return IDToBytes(id) == raw
}
