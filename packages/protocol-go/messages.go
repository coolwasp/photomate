package protocol

import "time"

type HandshakeReq struct {
	ProtocolVersion int         `json:"protocolVersion"`
	DeviceID        string      `json:"deviceId"`
	DeviceName      string      `json:"deviceName"`
	Platform        string      `json:"platform"`
	SessionID       string      `json:"sessionId"`
	NetworkType     NetworkType `json:"networkType"`
	FreeBytes       int64       `json:"freeBytes"`
}

type HandshakeRsp struct {
	ProtocolVersion int         `json:"protocolVersion"`
	DeviceID        string      `json:"deviceId"`
	DeviceName      string      `json:"deviceName"`
	Platform        string      `json:"platform"`
	SessionToken    string      `json:"sessionToken"`
	MaxStreams      int         `json:"maxStreams"`
	ImageChunkSize  int         `json:"imageChunkSize"`
	VideoChunkSize  int         `json:"videoChunkSize"`
	DataPort        int         `json:"dataPort"`
	ArchivePath     string      `json:"archivePath,omitempty"`
	IndexEpoch      int64       `json:"indexEpoch,omitempty"`
}

type FileMetaV2 struct {
	FileID       string   `json:"fileId"`
	Name         string   `json:"name"`
	Size         int64    `json:"size"`
	MimeType     string   `json:"mimeType"`
	ModifiedAt   int64    `json:"modifiedAt,omitempty"`
	SHA256       string   `json:"sha256"`
	ChunkSize    int      `json:"chunkSize"`
	ChunkCount   int      `json:"chunkCount"`
	ChunkHashes  []string `json:"chunkHashes,omitempty"`
}

type BatchInit struct {
	BatchID     string       `json:"batchId"`
	FileCount   int          `json:"fileCount"`
	TotalBytes  int64        `json:"totalBytes"`
	Overwrite   bool         `json:"overwrite"`
	Files       []FileMetaV2 `json:"files"`
}

type BatchInitAck struct {
	BatchID      string            `json:"batchId"`
	Accepted     bool              `json:"accepted"`
	Reason       string            `json:"reason,omitempty"`
	SkipFileIDs  []string          `json:"skipFileIds"` // 秒传跳过
	MissingChunks map[string][]int `json:"missingChunks,omitempty"` // fileId -> chunk indexes
}

type ChunkAck struct {
	BatchID    string `json:"batchId"`
	FileID     string `json:"fileId"`
	ChunkIndex int    `json:"chunkIndex"`
	OK         bool   `json:"ok"`
}

type FileCompleteMsg struct {
	BatchID   string `json:"batchId"`
	FileID    string `json:"fileId"`
	FileName  string `json:"fileName"`
	SavedPath string `json:"savedPath"`
	Size      int64  `json:"size"`
	Index     int    `json:"filesCompleted"`
	Total     int    `json:"filesTotal"`
}

type BatchProgress struct {
	BatchID           string  `json:"batchId"`
	TransferredBytes  int64   `json:"transferredBytes"`
	TotalBytes        int64   `json:"totalBytes"`
	Progress          float64 `json:"progress"`
	FilesCompleted    int     `json:"filesCompleted"`
	FilesTotal        int     `json:"filesTotal"`
	CurrentFileName   string  `json:"currentFileName,omitempty"`
	SpeedBps          int64   `json:"speedBps,omitempty"`
}

type BatchCompleteMsg struct {
	BatchID       string `json:"batchId"`
	SuccessCount  int    `json:"successCount"`
	SkipCount     int    `json:"skipCount"`
	FailCount     int    `json:"failCount"`
	TotalBytes    int64  `json:"totalBytes"`
	DurationMs    int64  `json:"durationMs"`
	FailedFileIDs []string `json:"failedFileIds,omitempty"`
}

type ControlMsg struct {
	BatchID string `json:"batchId"`
	Action  string `json:"action"` // pause | resume | cancel
	Reason  string `json:"reason,omitempty"`
}

type ErrorMsg struct {
	Code    string `json:"code"`
	Message string `json:"message"`
	FileID  string `json:"fileId,omitempty"`
	BatchID string `json:"batchId,omitempty"`
}

type DiscoveryPacket struct {
	Magic           string `json:"magic"`
	Version         int    `json:"version"`
	DeviceID        string `json:"deviceId"`
	DeviceName      string `json:"deviceName"`
	Platform        string `json:"platform"`
	IP              string `json:"ip"`
	SignalPort      int    `json:"signalPort"`
	DataPort        int    `json:"dataPort"`
	ProtocolVersion int    `json:"protocolVersion"`
	TransferMode    string `json:"transferMode,omitempty"`
	Timestamp       int64  `json:"timestamp"`
	Online          bool   `json:"online,omitempty"`
}

const (
	TransferModeWiFi = "wifi"
	TransferModeUSB  = "usb"
	TransferModeAuto = "auto"
)

func NewDiscoveryPacket(deviceID, deviceName, platform, ip, transferMode string) DiscoveryPacket {
	if transferMode == "" {
		transferMode = TransferModeWiFi
	}
	return DiscoveryPacket{
		Magic:           DiscoveryMagic,
		Version:         1,
		DeviceID:        deviceID,
		DeviceName:      deviceName,
		Platform:        platform,
		IP:              ip,
		SignalPort:      SignalPort,
		DataPort:        DataPort,
		ProtocolVersion: ProtocolVersion,
		TransferMode:    transferMode,
		Timestamp:       time.Now().UnixMilli(),
		Online:          true,
	}
}
