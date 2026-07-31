package protocol

import (
	"encoding/binary"
	"errors"
	"fmt"
	"io"
)

// MessageType TLV 报文类型（信令通道）
type MessageType uint16

const (
	MsgHandshakeReq  MessageType = 0x0101
	MsgHandshakeRsp  MessageType = 0x0102
	MsgBatchInit     MessageType = 0x0201
	MsgBatchInitAck  MessageType = 0x0202
	MsgChunkAck      MessageType = 0x0301
	MsgFileComplete  MessageType = 0x0302
	MsgBatchComplete MessageType = 0x0303
	MsgProgress      MessageType = 0x0401
	MsgControl       MessageType = 0x0402 // pause/resume/cancel
	MsgHeartbeat     MessageType = 0x0501
	MsgHeartbeatAck  MessageType = 0x0502
	MsgError         MessageType = 0x0601

	MsgDataChunk MessageType = 0x1001 // 数据通道专用
)

const (
	HeaderSize     = 6 // 4 len + 2 type
	UUIDSize       = 16
	ChunkHashSize  = 32
	DataHeaderSize = HeaderSize + UUIDSize + UUIDSize + 4 + ChunkHashSize
)

var ErrFrameTooLarge = errors.New("frame too large")
var ErrShortBuffer = errors.New("buffer too short")

// Frame 信令帧：[4字节长度][2字节类型][payload]
type Frame struct {
	Type    MessageType
	Payload []byte
}

func WriteFrame(w io.Writer, typ MessageType, payload []byte) error {
	if len(payload) > 16*1024*1024 {
		return ErrFrameTooLarge
	}
	header := make([]byte, HeaderSize)
	binary.BigEndian.PutUint32(header[0:4], uint32(len(payload)))
	binary.BigEndian.PutUint16(header[4:6], uint16(typ))
	if _, err := w.Write(header); err != nil {
		return err
	}
	if len(payload) == 0 {
		return nil
	}
	_, err := w.Write(payload)
	return err
}

func ReadFrame(r io.Reader) (Frame, error) {
	var hdr [HeaderSize]byte
	if _, err := io.ReadFull(r, hdr[:]); err != nil {
		return Frame{}, err
	}
	length := binary.BigEndian.Uint32(hdr[0:4])
	typ := MessageType(binary.BigEndian.Uint16(hdr[4:6]))
	if length > 16*1024*1024 {
		return Frame{}, ErrFrameTooLarge
	}
	payload := make([]byte, length)
	if length > 0 {
		if _, err := io.ReadFull(r, payload); err != nil {
			return Frame{}, err
		}
	}
	return Frame{Type: typ, Payload: payload}, nil
}

// DataChunkHeader 数据通道分片头（不含载荷）
// [BatchID 16][FileID 16][ChunkIndex 4][SHA256 32][Payload...]
type DataChunkHeader struct {
	BatchID    [UUIDSize]byte
	FileID     [UUIDSize]byte
	ChunkIndex uint32
	Hash       [ChunkHashSize]byte
}

func ParseDataChunkFrame(payload []byte) (DataChunkHeader, []byte, error) {
	if len(payload) < UUIDSize+UUIDSize+4+ChunkHashSize {
		return DataChunkHeader{}, nil, ErrShortBuffer
	}
	var h DataChunkHeader
	copy(h.BatchID[:], payload[0:UUIDSize])
	copy(h.FileID[:], payload[UUIDSize:UUIDSize*2])
	h.ChunkIndex = binary.BigEndian.Uint32(payload[UUIDSize*2 : UUIDSize*2+4])
	copy(h.Hash[:], payload[UUIDSize*2+4:UUIDSize*2+4+ChunkHashSize])
	data := payload[UUIDSize*2+4+ChunkHashSize:]
	return h, data, nil
}

func BuildDataChunkPayload(h DataChunkHeader, data []byte) []byte {
	out := make([]byte, UUIDSize+UUIDSize+4+ChunkHashSize+len(data))
	copy(out[0:UUIDSize], h.BatchID[:])
	copy(out[UUIDSize:UUIDSize*2], h.FileID[:])
	binary.BigEndian.PutUint32(out[UUIDSize*2:UUIDSize*2+4], h.ChunkIndex)
	copy(out[UUIDSize*2+4:UUIDSize*2+4+ChunkHashSize], h.Hash[:])
	copy(out[UUIDSize*2+4+ChunkHashSize:], data)
	return out
}

func ChunkSizeForMime(mime string, fileSize int64) int {
	if mime != "" && len(mime) >= 5 && mime[:5] == "video" {
		return VideoChunkSize
	}
	if fileSize > 10*1024*1024 {
		return VideoChunkSize
	}
	return ImageChunkSize
}

func ChunkCount(fileSize int64, chunkSize int) int {
	if fileSize <= 0 {
		return 0
	}
	n := int(fileSize) / chunkSize
	if int(fileSize)%chunkSize != 0 {
		n++
	}
	return n
}

func ParseUUID(s string) ([UUIDSize]byte, error) {
	var out [UUIDSize]byte
	// 支持 32 hex 或标准 UUID 去横线
	clean := make([]byte, 0, 32)
	for i := 0; i < len(s); i++ {
		c := s[i]
		if c == '-' {
			continue
		}
		clean = append(clean, c)
	}
	if len(clean) != 32 {
		return out, fmt.Errorf("invalid uuid: %s", s)
	}
	for i := 0; i < 16; i++ {
		var b byte
		for j := 0; j < 2; j++ {
			v := clean[i*2+j]
			b <<= 4
			switch {
			case v >= '0' && v <= '9':
				b |= v - '0'
			case v >= 'a' && v <= 'f':
				b |= v - 'a' + 10
			case v >= 'A' && v <= 'F':
				b |= v - 'A' + 10
			default:
				return out, fmt.Errorf("invalid hex in uuid")
			}
		}
		out[i] = b
		i++
	}
	return out, nil
}
