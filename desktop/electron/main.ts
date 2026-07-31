import { app, BrowserWindow, ipcMain, dialog, shell, Menu } from 'electron';
import { existsSync } from 'fs';
import { join } from 'path';
import { spawn } from 'child_process';
import {
  resolvePhotoSelectorExe,
  photoSelectorNotFoundMessage,
} from './utils/photo-selector';
import { DiscoveryService } from './services/discovery';
import { TransferServer } from './services/transfer-server';
import { ArchiveService } from './services/archive';
import { SyncIndexService } from './services/sync-index';
import { ConfigStore } from './services/config-store';
import { UsbMtpService } from './services/usb-mtp';
import { getLocalIp, getDeviceId, getDeviceName } from './utils/device';
import { getAdbDiagnostics, type AdbDiagnostics } from './utils/adb';
import { TRANSFER_PORT, type TransferMode } from '../../packages/protocol/typescript/protocol';
import { TransferLogger } from './utils/transfer-logger';
import { MobileApkService } from './services/mobile-apk-service';

let mainWindow: BrowserWindow | null = null;
let discoveryService: DiscoveryService | null = null;
let transferServer: TransferServer | null = null;
let archiveService: ArchiveService | null = null;
let syncIndexService: SyncIndexService | null = null;
let configStore: ConfigStore | null = null;
let usbMtpService: UsbMtpService | null = null;
let mobileApkService: MobileApkService | null = null;
let lastAdbDiagnostics: AdbDiagnostics | null = null;

let currentTransferMode: TransferMode = 'wifi';
let servicesStopped = false;

function stopServices(): void {
  if (servicesStopped) return;
  servicesStopped = true;
  discoveryService?.stop();
  transferServer?.stop();
  usbMtpService?.stopMonitoring();
  mobileApkService?.stop();
}

const isDev = !app.isPackaged;

function getTransferMode(): TransferMode {
  if (usbMtpService?.isUsbActive()) return 'usb';
  return currentTransferMode === 'auto' ? 'wifi' : currentTransferMode;
}

async function createWindow() {
  Menu.setApplicationMenu(null);

  mainWindow = new BrowserWindow({
    width: 880,
    height: 640,
    minWidth: 720,
    minHeight: 520,
    title: '影伴 PhotoMate',
    autoHideMenuBar: true,
    webPreferences: {
      preload: join(__dirname, 'preload.js'),
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: false,
    },
    show: false,
  });

  mainWindow.once('ready-to-show', () => {
    mainWindow?.show();
  });

  if (isDev) {
    mainWindow.loadURL('http://localhost:5173');
  } else {
    mainWindow.loadFile(join(__dirname, '../dist/index.html'));
  }

  mainWindow.on('closed', () => {
    mainWindow = null;
  });
}

async function initServices() {
  const deviceId = getDeviceId();
  const deviceName = getDeviceName();
  const platform =
    process.platform === 'win32'
      ? 'windows'
      : process.platform === 'darwin'
        ? 'macos'
        : 'linux';

  const defaultArchive = join(app.getPath('pictures'), '影伴备份');
  configStore = new ConfigStore(defaultArchive);

  const archivePath = configStore.getArchivePath();
  archiveService = new ArchiveService(archivePath);
  syncIndexService = new SyncIndexService(archivePath);

  transferServer = new TransferServer({
    deviceId,
    deviceName,
    platform,
    archiveService: archiveService!,
    syncIndex: syncIndexService!,
    getTransferMode,
    onProgress: (progress) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('transfer:progress', progress);
      }
    },
    onTransferStart: (info) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('transfer:started', info);
      }
    },
    onFileComplete: (file) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('transfer:file-complete', file);
      }
    },
    onTransferComplete: (summary) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('transfer:complete', summary);
      }
    },
    onTransferCancelled: (payload) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('transfer:cancelled', payload);
      }
    },
    onDeviceConnected: (device) => {
      mainWindow?.webContents.send('device:connected', device);
    },
    onDeviceDisconnected: (payload) => {
      mainWindow?.webContents.send('device:disconnected', payload);
    },
  });

  await transferServer.start();

  usbMtpService = new UsbMtpService({
    onDeviceAttached: (device) => {
      currentTransferMode = 'usb';
      mainWindow?.webContents.send('usb:attached', device);
    },
    onDeviceDetached: () => {
      currentTransferMode = 'wifi';
      mainWindow?.webContents.send('usb:detached');
    },
    onIosStatus: (msg) => {
      mainWindow?.webContents.send('ios:usb-status', msg);
    },
    onAdbDiagnostics: (diag) => {
      lastAdbDiagnostics = diag;
      mainWindow?.webContents.send('usb:adb-diagnostics', diag);
    },
  });

  discoveryService = new DiscoveryService({
    deviceId,
    deviceName,
    platform,
    getIp: () => {
      const ips = usbMtpService?.getBroadcastIps(getLocalIp()) ?? [getLocalIp()];
      return ips[0];
    },
    getBroadcastIps: () =>
      usbMtpService?.getBroadcastIps(getLocalIp()) ?? [getLocalIp()],
    getTransferMode,
    onDeviceFound: (device) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('device:found', device);
        mainWindow.webContents.send('device:presence', device);
      }
    },
    onDeviceLost: (deviceId) => {
      if (!mainWindow?.webContents.isDestroyed()) {
        mainWindow.webContents.send('device:lost', deviceId);
      }
    },
  });

  await discoveryService.start();
  usbMtpService.startMonitoring();

  mobileApkService = new MobileApkService();
}

function setupIpc() {
  ipcMain.handle('app:get-info', () => ({
    version: app.getVersion(),
    archivePath: archiveService?.getArchivePath(),
    localIp: getLocalIp(),
    transferMode: getTransferMode(),
    indexedFiles: syncIndexService?.getCount() ?? 0,
    adbDiagnostics: lastAdbDiagnostics ?? usbMtpService?.getAdbDiagnostics(),
    transferLogPath: TransferLogger.getLogPath(),
  }));

  ipcMain.handle('archive:open-folder', async () => {
    const path = archiveService?.getArchivePath();
    if (path) await shell.openPath(path);
  });

  ipcMain.handle('archive:select-folder', async () => {
    const result = await dialog.showOpenDialog(mainWindow!, {
      properties: ['openDirectory'],
      title: '选择备份保存位置',
    });
    if (!result.canceled && result.filePaths[0]) {
      const newPath = result.filePaths[0];
      configStore?.setArchivePath(newPath);
      archiveService?.setArchivePath(newPath);
      syncIndexService?.updateArchivePath(newPath);
      transferServer?.updateResumePath(newPath);
      return newPath;
    }
    return null;
  });

  ipcMain.handle('archive:get-stats', async () => {
    return new Promise((resolve) => {
      setImmediate(() => resolve(archiveService?.getStats()));
    });
  });

  ipcMain.handle('ai:open-filter', async () => {
    const selectorExe = resolvePhotoSelectorExe();
    const archivePath = archiveService?.getArchivePath() ?? '';

    if (!selectorExe) {
      await dialog.showMessageBox(mainWindow!, {
        type: 'warning',
        title: '未找到 PhotoSelector',
        message: '未能找到照片筛选工具 PhotoSelector.exe',
        detail: photoSelectorNotFoundMessage(),
        buttons: ['知道了'],
      });
      return { ok: false as const };
    }

    try {
      const child = spawn(selectorExe, archivePath ? [archivePath] : [], {
        detached: true,
        stdio: 'ignore',
        windowsHide: false,
      });
      child.unref();
      return { ok: true as const, path: selectorExe };
    } catch {
      await dialog.showMessageBox(mainWindow!, {
        type: 'error',
        title: '启动失败',
        message: '无法启动 PhotoSelector',
        detail: `路径：${selectorExe}`,
        buttons: ['知道了'],
      });
      return { ok: false as const };
    }
  });

  ipcMain.handle('ios:get-usb-status', () => usbMtpService?.getIosBridge().getStatus());

  ipcMain.handle('usb:get-adb-diagnostics', async () => {
    const diag = await getAdbDiagnostics(TRANSFER_PORT);
    lastAdbDiagnostics = diag;
    return diag;
  });

  ipcMain.handle('transfer:get-state', () => transferServer?.getState());

  ipcMain.handle('transfer:get-log-path', () => TransferLogger.getLogPath());

  ipcMain.handle('transfer:get-recent-logs', () => TransferLogger.getRecentEntries(80));

  ipcMain.handle('transfer:open-log', async () => {
    const logPath = TransferLogger.getLogPath();
    await shell.openPath(logPath);
    return logPath;
  });

  ipcMain.handle('transfer:open-log-folder', async () => {
    const logPath = TransferLogger.getLogPath();
    const { dirname } = await import('path');
    await shell.openPath(dirname(logPath));
    return logPath;
  });

  ipcMain.handle('mobile-app:get-install-info', async () => {
    if (!mobileApkService) {
      mobileApkService = new MobileApkService();
    }
    return mobileApkService.getInstallInfo();
  });

  ipcMain.handle('mobile-app:open-apk-folder', async () => {
    if (!mobileApkService) {
      mobileApkService = new MobileApkService();
    }
    const info = await mobileApkService.getInstallInfo();
    if (info.apkPath && existsSync(info.apkPath)) {
      shell.showItemInFolder(info.apkPath);
    } else {
      await shell.openPath(info.apkDir);
    }
    return info.apkDir;
  });
}

app.whenReady().then(async () => {
  TransferLogger.info('INIT', '影伴桌面端启动', {
    version: app.getVersion(),
    logPath: TransferLogger.getLogPath(),
  });
  await initServices();
  setupIpc();
  await createWindow();

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow();
  });
});

app.on('window-all-closed', () => {
  stopServices();
  if (process.platform !== 'darwin') app.quit();
});

app.on('before-quit', () => {
  stopServices();
});
