import { contextBridge, ipcRenderer } from 'electron';

contextBridge.exposeInMainWorld('photomate', {
  getAppInfo: () => ipcRenderer.invoke('app:get-info'),
  openArchiveFolder: () => ipcRenderer.invoke('archive:open-folder'),
  selectArchiveFolder: () => ipcRenderer.invoke('archive:select-folder'),
  getArchiveStats: () => ipcRenderer.invoke('archive:get-stats'),
  openAiFilter: () => ipcRenderer.invoke('ai:open-filter'),
  getTransferState: () => ipcRenderer.invoke('transfer:get-state'),
  getAdbDiagnostics: () => ipcRenderer.invoke('usb:get-adb-diagnostics'),
  getTransferLogPath: () => ipcRenderer.invoke('transfer:get-log-path'),
  getRecentTransferLogs: () => ipcRenderer.invoke('transfer:get-recent-logs'),
  openTransferLog: () => ipcRenderer.invoke('transfer:open-log'),
  openTransferLogFolder: () => ipcRenderer.invoke('transfer:open-log-folder'),

  getMobileAppInstallInfo: () => ipcRenderer.invoke('mobile-app:get-install-info'),
  openMobileApkFolder: () => ipcRenderer.invoke('mobile-app:open-apk-folder'),

  onDeviceFound: (callback: (device: unknown) => void) => {
    ipcRenderer.on('device:found', (_e, device) => callback(device));
  },
  onDeviceConnected: (callback: (device: unknown) => void) => {
    ipcRenderer.on('device:connected', (_e, device) => callback(device));
  },
  onDeviceDisconnected: (callback: (payload: unknown) => void) => {
    ipcRenderer.on('device:disconnected', (_e, payload) => callback(payload));
  },
  onDevicePresence: (callback: (device: unknown) => void) => {
    ipcRenderer.on('device:presence', (_e, device) => callback(device));
  },
  onDeviceLost: (callback: (deviceId: string) => void) => {
    ipcRenderer.on('device:lost', (_e, deviceId) => callback(deviceId as string));
  },
  onTransferProgress: (callback: (progress: unknown) => void) => {
    ipcRenderer.on('transfer:progress', (_e, progress) => callback(progress));
  },
  onTransferStarted: (callback: (info: unknown) => void) => {
    ipcRenderer.on('transfer:started', (_e, info) => callback(info));
  },
  onFileComplete: (callback: (file: unknown) => void) => {
    ipcRenderer.on('transfer:file-complete', (_e, file) => callback(file));
  },
  onTransferComplete: (callback: (summary: unknown) => void) => {
    ipcRenderer.on('transfer:complete', (_e, summary) => callback(summary));
  },
  onTransferCancelled: (callback: (payload: unknown) => void) => {
    ipcRenderer.on('transfer:cancelled', (_e, payload) => callback(payload));
  },
  onUsbAttached: (callback: (device: unknown) => void) => {
    ipcRenderer.on('usb:attached', (_e, device) => callback(device));
  },
  onUsbDetached: (callback: () => void) => {
    ipcRenderer.on('usb:detached', () => callback());
  },
  onIosUsbStatus: (callback: (msg: string) => void) => {
    ipcRenderer.on('ios:usb-status', (_e, msg) => callback(msg as string));
  },
  onAdbDiagnostics: (callback: (diag: unknown) => void) => {
    ipcRenderer.on('usb:adb-diagnostics', (_e, diag) => callback(diag));
  },
});
