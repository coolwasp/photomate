package protocol

const (
	ProtocolVersion = 2
	AppName         = "PhotoMate"
	AppNameCN       = "影伴"

	DiscoveryPort = 52888
	SignalPort    = 52889
	DataPort      = 52892
	ApkHTTPPort   = 52891

	DiscoveryMagic     = "PHOTOMATE_DISCOVER_v2"
	DiscoveryInterval  = 2 // seconds
	HeartbeatInterval  = 3  // seconds
	HeartbeatTimeout   = 45 // seconds; batch init may block read loop briefly on huge batches
	HandshakeTimeout   = 10 // seconds

	ImageChunkSize = 256 * 1024
	VideoChunkSize = 4 * 1024 * 1024

	WifiMaxStreams     = 8
	CellularMaxStreams = 3
	// UsbMaxStreams adb reverse 多路并行易堵导致 CHUNK_ACK 超时，限制为 2
	UsbMaxStreams = 2

	BatchRetentionDays = 7
)

type SessionState string

const (
	StateHandshake       SessionState = "SESSION_HANDSHAKE"
	StateBatchInit       SessionState = "BATCH_TASK_INIT"
	StateTransferRunning SessionState = "TRANSFER_RUNNING"
	StateTransferPaused  SessionState = "TRANSFER_PAUSED"
	StateTransferSuspend SessionState = "TRANSFER_SUSPEND_NET"
	StateFileMerge       SessionState = "FILE_MERGE_VERIFY"
	StateBatchSuccess    SessionState = "BATCH_FINISH_SUCCESS"
	StateBatchPartial    SessionState = "BATCH_FINISH_PARTIAL_FAIL"
	StateClosedNormal    SessionState = "SESSION_CLOSED_NORMAL"
	StateClosedAbnormal  SessionState = "SESSION_CLOSED_ABNORMAL"
)

type NetworkType string

const (
	NetWiFi      NetworkType = "wifi"
	NetCellular  NetworkType = "cellular"
	NetUSB       NetworkType = "usb"
	NetUnknown   NetworkType = "unknown"
)
