export interface DeviceInfo {
  deviceId: string;
  deviceName: string;
  platform: string;
  ip: string;
  port: number;
  transferMode: string;
  lastSeen?: number;
}

export interface TransferProgress {
  fileId: string;
  transferredBytes: number;
  totalBytes: number;
  speed: number;
  eta: number;
  progress: number;
  filesCompleted?: number;
  filesTotal?: number;
  currentFileName?: string;
}

export interface ArchiveStats {
  totalFiles: number;
  totalSize: number;
  yearMonths: string[];
}

export interface AdbDiagnostics {
  adbPath: string | null;
  adbAvailable: boolean;
  devices: string[];
  unauthorized: string[];
  offline: string[];
  reverseActive: boolean;
  message: string;
  hint: string;
}

export interface AppInfo {
  version: string;
  archivePath: string;
  localIp: string;
  transferMode?: string;
  indexedFiles?: number;
  adbDiagnostics?: AdbDiagnostics | null;
  transferLogPath?: string;
}

export interface TransferLogEntry {
  time: string;
  level: 'INFO' | 'WARN' | 'ERROR';
  tag: string;
  message: string;
  data?: Record<string, unknown>;
}

export interface MobileAppInstallInfo {
  available: boolean;
  downloadUrl: string;
  qrDataUrl: string;
  apkPath: string;
  apkDir: string;
  fileSize: number;
  fileSizeLabel: string;
  localIp: string;
  port: number;
  message: string;
}

export interface PhotoMateAPI {
  getAppInfo: () => Promise<AppInfo>;
  openArchiveFolder: () => Promise<void>;
  selectArchiveFolder: () => Promise<string | null>;
  getArchiveStats: () => Promise<ArchiveStats>;
  openAiFilter: () => Promise<{ ok: boolean; path?: string }>;
  getTransferState: () => Promise<unknown>;
  getAdbDiagnostics: () => Promise<AdbDiagnostics>;
  getTransferLogPath: () => Promise<string>;
  getRecentTransferLogs: () => Promise<TransferLogEntry[]>;
  openTransferLog: () => Promise<string>;
  openTransferLogFolder: () => Promise<string>;
  getMobileAppInstallInfo: () => Promise<MobileAppInstallInfo>;
  openMobileApkFolder: () => Promise<string>;
  onDeviceFound: (callback: (device: DeviceInfo) => void) => void;
  onDeviceConnected: (callback: (device: DeviceInfo) => void) => void;
  onDeviceDisconnected?: (callback: (payload: {
    deviceId: string;
    deviceName?: string;
    connectedClients: number;
  }) => void) => void;
  onDevicePresence?: (callback: (device: DeviceInfo) => void) => void;
  onDeviceLost?: (callback: (deviceId: string) => void) => void;
  onTransferStarted?: (callback: (info: { filesTotal: number; totalBytes: number }) => void) => void;
  onTransferProgress: (callback: (progress: TransferProgress) => void) => void;
  onFileComplete: (callback: (file: unknown) => void) => void;
  onTransferComplete: (callback: (summary: unknown) => void) => void;
  onTransferCancelled?: (callback: (payload: {
    reason: string;
    deviceId?: string;
    deviceName?: string;
  }) => void) => void;
  onUsbAttached: (callback: (device: unknown) => void) => void;
  onUsbDetached: (callback: () => void) => void;
  onIosUsbStatus?: (callback: (msg: string) => void) => void;
  onAdbDiagnostics?: (callback: (diag: AdbDiagnostics) => void) => void;
}

declare global {
  interface Window {
    photomate: PhotoMateAPI;
  }
}

export {};
