/**
 * PhotoMate Protocol - TypeScript implementation
 * Mirrors Dart protocol for Electron desktop端
 */

export const PROTOCOL_VERSION = 1;
export const APP_NAME = 'PhotoMate';
export const APP_NAME_CN = '影伴';

export const DISCOVERY_PORT = 52888;
export const TRANSFER_PORT = 52889;
export const DATA_PORT = 52892;
export const MTP_PORT = 52890;
export const BROADCAST_ADDRESS = '255.255.255.255';
export const DISCOVERY_INTERVAL_MS = 2000;
export const HEARTBEAT_INTERVAL_MS = 5000;
export const CHUNK_SIZE = 256 * 1024;
export const MESSAGE_DELIMITER = '\n';
export const DISCOVERY_MAGIC = 'PHOTOMATE_DISCOVER_v1';

export type TransferMode = 'wifi' | 'usb' | 'auto';
export type DevicePlatform = 'android' | 'ios' | 'windows' | 'macos' | 'linux';

export const MessageType = {
  HANDSHAKE: 'handshake',
  DEVICE_LIST: 'device_list',
  FILE_LIST: 'file_list',
  FILE_START: 'file_start',
  FILE_CHUNK: 'file_chunk',
  FILE_COMPLETE: 'file_complete',
  RESUME_REQUEST: 'resume_request',
  TRANSFER_PROGRESS: 'transfer_progress',
  PING: 'ping',
  PONG: 'pong',
  ARCHIVE_NOTIFY: 'archive_notify',
  ERROR: 'error',
  TRANSFER_COMPLETE: 'transfer_complete',
  TRANSFER_CANCEL: 'transfer_cancel',
  FILE_LIST_ACK: 'file_list_ack',
} as const;

export interface HandshakeMessage {
  type: typeof MessageType.HANDSHAKE;
  version: number;
  deviceId: string;
  deviceName: string;
  platform: string;
  transferMode: TransferMode;
  capabilities: string[];
}

export interface FileMeta {
  id: string;
  name: string;
  path: string;
  size: number;
  mimeType: string;
  createdAt?: number;
  modifiedAt?: number;
  exif?: Record<string, unknown>;
  hash?: string;
  transferredBytes?: number;
}

export interface FileListMessage {
  type: typeof MessageType.FILE_LIST;
  files: FileMeta[];
  incremental: boolean;
  batchId?: string;
}

export interface FileStartMessage {
  type: typeof MessageType.FILE_START;
  file: FileMeta;
  resumeFrom: number;
}

export interface FileChunkHeader {
  type: typeof MessageType.FILE_CHUNK;
  fileId: string;
  offset: number;
  length: number;
  isLast: boolean;
}

export interface TransferProgressMessage {
  type: typeof MessageType.TRANSFER_PROGRESS;
  fileId: string;
  /** 批次已接收/发送字节（整批累计，非单文件） */
  transferredBytes: number;
  /** 批次总字节（FILE_LIST 后需接收的文件大小之和） */
  totalBytes: number;
  speed: number;
  eta: number;
  progress: number;
  filesCompleted?: number;
  filesTotal?: number;
  currentFileName?: string;
}

export interface DeviceInfo {
  deviceId: string;
  deviceName: string;
  platform: string;
  ip: string;
  port: number;
  transferMode: TransferMode;
  lastSeen?: number;
}

export interface DiscoveryPacket {
  magic: string;
  version: number;
  deviceId: string;
  deviceName: string;
  platform: string;
  ip: string;
  port: number;
  transferMode: TransferMode;
  timestamp: number;
  online?: boolean;
}

export interface FileListAckMessage {
  type: typeof MessageType.FILE_LIST_ACK;
  skipIds: string[];
  resumeOffsets: Record<string, number>;
  batchId?: string;
}

export interface ArchiveNotifyMessage {
  type: typeof MessageType.ARCHIVE_NOTIFY;
  archivePath: string;
  fileCount: number;
  yearMonth?: string;
}

export interface TransferCompleteMessage {
  type: typeof MessageType.TRANSFER_COMPLETE;
  fileCount: number;
  totalBytes: number;
  batchId?: string;
}

export interface TransferCancelMessage {
  type: typeof MessageType.TRANSFER_CANCEL;
  reason?: string;
  batchId?: string;
  fileId?: string;
}

export type PhotoMateMessage =
  | HandshakeMessage
  | FileListMessage
  | FileListAckMessage
  | FileStartMessage
  | TransferProgressMessage
  | ArchiveNotifyMessage
  | TransferCompleteMessage
  | TransferCancelMessage;
