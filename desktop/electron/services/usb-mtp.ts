import { TRANSFER_PORT, DATA_PORT } from '../../../packages/protocol/typescript/protocol';
import { IosUsbBridge } from './ios-usb-bridge';
import { getAppleUsbNetworkIps } from './usb-network';
import { getAdbDiagnostics, runAdb, type AdbDiagnostics } from '../utils/adb';

export interface UsbDevice {
  id: string;
  name: string;
  platform: 'android' | 'ios';
  message?: string;
}

interface UsbMtpOptions {
  onDeviceAttached: (device: UsbDevice) => void;
  onDeviceDetached: () => void;
  onIosStatus?: (status: string) => void;
  onAdbDiagnostics?: (diag: AdbDiagnostics) => void;
  getDiscoveryIps?: () => string[];
}

/**
 * USB 有线传输调度
 * - Android: adb reverse（手机 127.0.0.1 → PC 52889）
 * - iOS: libimobiledevice/go-ios + USB 网卡 IP
 */
export class UsbMtpService {
  private options: UsbMtpOptions;
  private monitorTimer: NodeJS.Timeout | null = null;
  private lastDeviceId: string | null = null;
  private lastPlatform: 'android' | 'ios' | null = null;
  private reverseActive = false;
  private iosBridge = new IosUsbBridge();
  private lastAdbDiagnostics: AdbDiagnostics | null = null;

  constructor(options: UsbMtpOptions) {
    this.options = options;
  }

  startMonitoring(): void {
    this.monitorTimer = setInterval(() => this.checkDevices(), 3000);
    this.checkDevices();
  }

  isUsbActive(): boolean {
    return this.lastDeviceId != null;
  }

  getIosBridge(): IosUsbBridge {
    return this.iosBridge;
  }

  getAdbDiagnostics(): AdbDiagnostics | null {
    return this.lastAdbDiagnostics;
  }

  getBroadcastIps(wifiIp: string): string[] {
    const ips = new Set<string>();

    if (this.lastPlatform === 'android' && this.reverseActive) {
      ips.add('127.0.0.1');
    }

    if (this.lastPlatform === 'ios') {
      for (const ip of getAppleUsbNetworkIps()) {
        ips.add(ip);
      }
    }

    ips.add(wifiIp);
    return Array.from(ips);
  }

  private async checkDevices(): Promise<void> {
    const androidConnected = await this.checkAndroidAdb();
    if (androidConnected) {
      if (this.lastPlatform === 'ios') {
        await this.iosBridge.detach();
        this.lastPlatform = 'android';
      }
      return;
    }

    if (this.lastPlatform === 'android') {
      await this.removeAdbReverse();
      this.lastDeviceId = null;
      this.lastPlatform = null;
      this.options.onDeviceDetached();
    }

    await this.checkIosUsb();
  }

  private async setupAdbReverse(): Promise<boolean> {
    try {
      for (const port of [TRANSFER_PORT, DATA_PORT]) {
        try {
          await runAdb(['reverse', '--remove', `tcp:${port}`]);
        } catch {
          // 忽略 remove 失败
        }
        await runAdb(['reverse', `tcp:${port}`, `tcp:${port}`]);
      }
      this.reverseActive = true;
      return true;
    } catch {
      this.reverseActive = false;
      return false;
    }
  }

  private async removeAdbReverse(): Promise<void> {
    if (!this.reverseActive) return;
    try {
      for (const port of [TRANSFER_PORT, DATA_PORT]) {
        try {
          await runAdb(['reverse', '--remove', `tcp:${port}`]);
        } catch {
          // 忽略
        }
      }
    } catch {
      // 静默
    }
    this.reverseActive = false;
  }

  private async checkAndroidAdb(): Promise<boolean> {
    const diag = await getAdbDiagnostics(TRANSFER_PORT);
    this.lastAdbDiagnostics = diag;
    this.options.onAdbDiagnostics?.(diag);

    if (!diag.adbAvailable || diag.devices.length === 0) {
      return false;
    }

    const deviceId = diag.devices[0];
    const reverseOk = diag.reverseActive || (await this.setupAdbReverse());

    if (deviceId !== this.lastDeviceId) {
      if (this.lastPlatform === 'ios') {
        await this.iosBridge.detach();
      }
      this.lastDeviceId = deviceId;
      this.lastPlatform = 'android';
      this.options.onDeviceAttached({
        id: deviceId,
        name: 'Android 手机 (USB)',
        platform: 'android',
        message: reverseOk
          ? 'adb reverse 已启用，手机可通过有线传输'
          : '已检测到手机，但 adb reverse 配置失败，请查看 USB 诊断提示',
      });
    } else if (!reverseOk) {
      await this.setupAdbReverse();
    }

    return true;
  }

  private async checkIosUsb(): Promise<void> {
    const status = await this.iosBridge.attach();

    if (status.available && status.device) {
      const deviceId = status.device.udid;
      if (deviceId !== this.lastDeviceId) {
        if (this.lastPlatform === 'android') {
          await this.removeAdbReverse();
        }
        this.lastDeviceId = deviceId;
        this.lastPlatform = 'ios';
        this.options.onIosStatus?.(status.message);
        this.options.onDeviceAttached({
          id: deviceId,
          name: status.device.name,
          platform: 'ios',
          message: status.message,
        });
      }
    } else if (this.lastPlatform === 'ios' && this.lastDeviceId) {
      await this.iosBridge.detach();
      this.lastDeviceId = null;
      this.lastPlatform = null;
      this.options.onDeviceDetached();
    }
  }

  stopMonitoring(): void {
    if (this.monitorTimer) clearInterval(this.monitorTimer);
    this.removeAdbReverse();
    this.iosBridge.detach();
  }
}
