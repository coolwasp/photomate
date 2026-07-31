import { defineStore } from 'pinia';
import { ref, computed } from 'vue';
import type { DeviceInfo, TransferProgress, ArchiveStats, AppInfo, AdbDiagnostics } from '../types/photomate';

export const useAppStore = defineStore('app', () => {
  const appInfo = ref<AppInfo | null>(null);
  const devices = ref<DeviceInfo[]>([]);
  const connectedDevice = ref<DeviceInfo | null>(null);
  const connectedTcpDevices = ref<DeviceInfo[]>([]);
  const usbConnected = ref(false);
  const usbMessage = ref('');
  const adbDiagnostics = ref<AdbDiagnostics | null>(null);
  const transferProgress = ref<TransferProgress | null>(null);
  const isTransferring = ref(false);
  const completedFiles = ref(0);
  const filesTotal = ref(0);
  const currentFileName = ref('');
  const archiveStats = ref<ArchiveStats | null>(null);
  const lastTransferSummary = ref<{ fileCount: number; totalBytes: number } | null>(null);
  let listenersBound = false;

  const connectionStatus = computed(() => {
    const tcpNames = connectedTcpDevices.value
      .map((d) => d.deviceName?.trim() || '手机')
      .filter(Boolean);
    const namesText = tcpNames.join('、');

    if (usbConnected.value) {
      return {
        label: usbMessage.value ? '有线已连接' : '有线已连接',
        hint: usbMessage.value || 'USB 数据线传输模式，WiFi 断了也能传',
        icon: '🔌',
        deviceNames: namesText,
      };
    }
    const adb = adbDiagnostics.value;
    if (adb && !adb.adbAvailable) {
      return {
        label: 'USB 调试未就绪',
        hint: adb.hint || adb.message,
        icon: '⚠️',
        deviceNames: '',
      };
    }
    if (adb && adb.adbAvailable && adb.devices.length === 0) {
      return {
        label: '等待 USB 设备',
        hint: adb.hint || adb.message,
        icon: '🔌',
        deviceNames: '',
      };
    }
    if (isTransferring.value && tcpNames.length > 0) {
      if (tcpNames.length === 1) {
        return {
          label: `正在接收 · ${tcpNames[0]}`,
          hint: '正在接收照片备份...',
          icon: '📥',
          deviceNames: namesText,
        };
      }
      return {
        label: `正在接收 · ${tcpNames[0]} 等 ${tcpNames.length} 台`,
        hint: `${namesText} 已连接`,
        icon: '📥',
        deviceNames: namesText,
      };
    }
    if (connectedTcpDevices.value.length === 1) {
      const device = connectedTcpDevices.value[0];
      const name = device.deviceName?.trim() || '手机';
      return {
        label: name,
        hint: '已连接，可以接收照片',
        icon: '✅',
        deviceNames: name,
      };
    }
    if (connectedTcpDevices.value.length > 1) {
      return {
        label: `${connectedTcpDevices.value.length} 台已连接`,
        hint: namesText,
        icon: '✅',
        deviceNames: namesText,
      };
    }
    if (connectedDevice.value?.deviceName) {
      const name = connectedDevice.value.deviceName.trim() || '手机';
      return {
        label: name,
        hint: '已连接，可以接收照片',
        icon: '✅',
        deviceNames: name,
      };
    }
    if (devices.value.length > 0) {
      const discovered = devices.value
        .map((d) => d.deviceName?.trim())
        .filter(Boolean)
        .join('、');
      return {
        label: '发现手机',
        hint: discovered ? `${discovered} 在线` : '等待手机连接...',
        icon: '📱',
        deviceNames: discovered,
      };
    }
    return {
      label: '等待连接',
      hint: '请确保手机和电脑在同一 WiFi',
      icon: '📡',
      deviceNames: '',
    };
  });

  const connectedDeviceNamesLabel = computed(
    () => connectionStatus.value.deviceNames || connectionStatus.value.label,
  );

  const isConnected = computed(
    () => connectedTcpDevices.value.length > 0 || !!connectedDevice.value || usbConnected.value,
  );

  function normalizeConnectedDevice(raw: Record<string, unknown>): DeviceInfo {
    const deviceId = String(raw.deviceId ?? raw.clientId ?? '').trim();
    const deviceName = String(raw.deviceName ?? '').trim() || '手机';
    const clientId = String(raw.clientId ?? '');
    const ipFromClient = clientId.includes(':') ? clientId.split(':')[0] : '';

    return {
      deviceId: deviceId || clientId || `tcp-${Date.now()}`,
      deviceName,
      platform: String(raw.platform ?? 'unknown'),
      ip: String(raw.ip ?? ipFromClient),
      port: Number(raw.port ?? 52889),
      transferMode: String(raw.transferMode ?? 'wifi'),
    };
  }

  function normalizeTransferProgress(progress: TransferProgress): TransferProgress {
    const totalBytes = progress.totalBytes ?? 0;
    const transferredBytes =
      totalBytes > 0
        ? Math.min(Math.max(0, progress.transferredBytes), totalBytes)
        : Math.max(0, progress.transferredBytes);
    const ratio =
      totalBytes > 0
        ? transferredBytes / totalBytes
        : (progress.progress ?? 0);

    return {
      ...progress,
      totalBytes,
      transferredBytes,
      progress: Math.min(1, Math.max(0, ratio)),
    };
  }

  function resetTransferUi() {
    isTransferring.value = false;
    transferProgress.value = null;
    currentFileName.value = '';
    completedFiles.value = 0;
    filesTotal.value = 0;
  }

  function bindListeners() {
    if (listenersBound) return;
    listenersBound = true;

    window.photomate.onDeviceFound((device) => {
      const info = device as DeviceInfo;
      const idx = devices.value.findIndex((d) => d.deviceId === info.deviceId);
      if (idx >= 0) {
        devices.value[idx] = info;
      } else {
        devices.value.push(info);
      }
    });

    window.photomate.onDevicePresence?.((device) => {
      const info = device as DeviceInfo;
      const idx = devices.value.findIndex((d) => d.deviceId === info.deviceId);
      if (idx >= 0) {
        devices.value[idx] = info;
      } else {
        devices.value.push(info);
      }
    });

    window.photomate.onDeviceLost?.((deviceId) => {
      devices.value = devices.value.filter((d) => d.deviceId !== deviceId);
    });

    window.photomate.onDeviceConnected((device) => {
      const info = normalizeConnectedDevice(device as unknown as Record<string, unknown>);
      const idx = connectedTcpDevices.value.findIndex((d) => d.deviceId === info.deviceId);
      if (idx >= 0) {
        connectedTcpDevices.value[idx] = info;
      } else {
        connectedTcpDevices.value.push(info);
      }
      connectedDevice.value = info;
    });

    window.photomate.onDeviceDisconnected?.((payload) => {
      const { deviceId } = payload as { deviceId: string };
      connectedTcpDevices.value = connectedTcpDevices.value.filter((d) => d.deviceId !== deviceId);
      if (connectedDevice.value?.deviceId === deviceId) {
        connectedDevice.value =
          connectedTcpDevices.value[connectedTcpDevices.value.length - 1] ?? null;
      }
      if (isTransferring.value) {
        resetTransferUi();
      }
    });

    window.photomate.onTransferStarted?.((info) => {
      const payload = info as { filesTotal: number; totalBytes: number };
      isTransferring.value = true;
      lastTransferSummary.value = null;
      completedFiles.value = 0;
      filesTotal.value = payload.filesTotal ?? 0;
      currentFileName.value = '';
      transferProgress.value = normalizeTransferProgress({
        fileId: '',
        transferredBytes: 0,
        totalBytes: payload.totalBytes ?? 0,
        speed: 0,
        eta: 0,
        progress: 0,
        filesCompleted: 0,
        filesTotal: payload.filesTotal ?? 0,
      });
    });

    window.photomate.onTransferProgress((progress) => {
      const payload = normalizeTransferProgress(progress as TransferProgress);
      transferProgress.value = payload;
      isTransferring.value = true;
      if (payload.filesCompleted != null) {
        completedFiles.value = payload.filesCompleted;
      }
      if (payload.filesTotal != null) {
        filesTotal.value = payload.filesTotal;
      }
      if (payload.currentFileName) {
        currentFileName.value = payload.currentFileName;
      }
    });

    window.photomate.onFileComplete((file) => {
      const payload = file as { filesCompleted?: number; filesTotal?: number };
      if (payload.filesCompleted != null) {
        completedFiles.value = payload.filesCompleted;
      }
      if (payload.filesTotal != null) {
        filesTotal.value = payload.filesTotal;
      }
    });

    window.photomate.onTransferComplete((summary) => {
      isTransferring.value = false;
      transferProgress.value = null;
      currentFileName.value = '';
      lastTransferSummary.value = summary as { fileCount: number; totalBytes: number };

      window.setTimeout(() => {
        window.photomate.getArchiveStats().then((stats) => {
          archiveStats.value = stats;
        });
        window.photomate.getAppInfo().then((info) => {
          appInfo.value = info;
        });
      }, 0);
    });

    window.photomate.onTransferCancelled?.(() => {
      resetTransferUi();
    });

    window.photomate.onUsbAttached((device) => {
      usbConnected.value = true;
      usbMessage.value = (device as { message?: string })?.message ?? '';
    });

    window.photomate.onUsbDetached(() => {
      usbConnected.value = false;
      usbMessage.value = '';
    });

    window.photomate.onIosUsbStatus?.((msg: string) => {
      usbMessage.value = msg;
    });

    window.photomate.onAdbDiagnostics?.((diag) => {
      adbDiagnostics.value = diag as AdbDiagnostics;
    });
  }

  async function init() {
    bindListeners();
    appInfo.value = await window.photomate.getAppInfo();
    adbDiagnostics.value = appInfo.value?.adbDiagnostics ?? null;
    archiveStats.value = await window.photomate.getArchiveStats();
  }

  async function openArchiveFolder() {
    await window.photomate.openArchiveFolder();
  }

  async function selectArchiveFolder() {
    const path = await window.photomate.selectArchiveFolder();
    if (path) {
      appInfo.value = await window.photomate.getAppInfo();
      archiveStats.value = await window.photomate.getArchiveStats();
    }
  }

  async function openAiFilter() {
    await window.photomate.openAiFilter();
  }

  async function openTransferLog() {
    await window.photomate.openTransferLogFolder();
    appInfo.value = await window.photomate.getAppInfo();
  }

  function formatSize(bytes: number): string {
    if (bytes < 1024) return `${bytes} B`;
    if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
    if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
    return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
  }

  return {
    appInfo,
    devices,
    connectedDevice,
    connectedTcpDevices,
    usbConnected,
    usbMessage,
    adbDiagnostics,
    transferProgress,
    isTransferring,
    completedFiles,
    filesTotal,
    currentFileName,
    archiveStats,
    lastTransferSummary,
    connectionStatus,
    connectedDeviceNamesLabel,
    isConnected,
    init,
    openArchiveFolder,
    selectArchiveFolder,
    openAiFilter,
    openTransferLog,
    formatSize,
  };
});
