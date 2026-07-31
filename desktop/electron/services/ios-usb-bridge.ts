import { exec, spawn, ChildProcess } from 'child_process';
import { promisify } from 'util';
import { TRANSFER_PORT } from '../../../packages/protocol/typescript/protocol';

const execAsync = promisify(exec);

export interface IosDevice {
  udid: string;
  name: string;
  source: 'libimobiledevice' | 'go-ios' | 'system_profiler';
}

export interface IosUsbBridgeStatus {
  available: boolean;
  device: IosDevice | null;
  tools: {
    ideviceId: boolean;
    iproxy: boolean;
    goIos: boolean;
  };
  tunnelActive: boolean;
  message: string;
}

/**
 * iOS USB 桥接：检测 libimobiledevice / go-ios，启动 iproxy 辅助隧道
 * 详见 docs/IOS_USB.md
 */
export class IosUsbBridge {
  private iproxyProcess: ChildProcess | null = null;
  private goIosProcess: ChildProcess | null = null;
  private lastDevice: IosDevice | null = null;

  private tools = {
    ideviceId: false,
    iproxy: false,
    goIos: false,
  };

  async detectTools(): Promise<void> {
    this.tools.ideviceId = await this.commandExists('idevice_id');
    this.tools.iproxy = await this.commandExists('iproxy');
    this.tools.goIos = await this.commandExists('ios');
  }

  private async commandExists(cmd: string): Promise<boolean> {
    try {
      if (process.platform === 'win32') {
        await execAsync(`where ${cmd}`);
      } else {
        await execAsync(`which ${cmd}`);
      }
      return true;
    } catch {
      return false;
    }
  }

  async listDevices(): Promise<IosDevice[]> {
    await this.detectTools();
    const devices: IosDevice[] = [];

    if (this.tools.ideviceId) {
      try {
        const { stdout } = await execAsync('idevice_id -l');
        for (const udid of stdout.trim().split('\n').filter(Boolean)) {
          devices.push({ udid, name: 'iPhone/iPad', source: 'libimobiledevice' });
        }
      } catch {
        // 无设备或未信任
      }
    }

    if (devices.length === 0 && this.tools.goIos) {
      try {
        const { stdout } = await execAsync('ios list');
        const json = JSON.parse(stdout) as { deviceList?: string[] };
        for (const udid of json.deviceList ?? []) {
          devices.push({ udid, name: 'iPhone/iPad', source: 'go-ios' });
        }
      } catch {
        // 解析失败
      }
    }

    if (devices.length === 0 && process.platform === 'darwin') {
      try {
        const { stdout } = await execAsync('system_profiler SPUSBDataType -json');
        const data = JSON.parse(stdout) as { SPUSBDataType?: unknown[] };
        if (JSON.stringify(data).match(/iPhone|iPad/)) {
          devices.push({
            udid: 'usb-detected',
            name: 'iPhone/iPad (USB)',
            source: 'system_profiler',
          });
        }
      } catch {
        // 静默
      }
    }

    return devices;
  }

  /**
   * 启动 iproxy 辅助隧道（WiFi 同步已配对设备，-n 网络模式）
   * 注意：iproxy 方向为 PC→Device，此处用于保持 usbmux 配对通道活跃
   */
  async startTunnel(device?: IosDevice): Promise<boolean> {
    await this.stopTunnel();

    if (this.tools.goIos) {
      return this.startGoIosForward(device);
    }

    if (this.tools.iproxy) {
      return this.startIproxy(device);
    }

    return false;
  }

  private startIproxy(device?: IosDevice): boolean {
    try {
      const portMapping = `${TRANSFER_PORT}:${TRANSFER_PORT}`;
      const args: string[] = [];

      if (device?.udid && device.udid !== 'usb-detected') {
        args.push('-u', device.udid);
      }

      // USB 优先，-n 允许 WiFi 同步已配对设备降级
      args.push('-l', '-n', portMapping);

      this.iproxyProcess = spawn('iproxy', args, {
        stdio: 'ignore',
        detached: false,
      });

      this.iproxyProcess.on('error', () => {
        this.iproxyProcess = null;
      });

      return true;
    } catch {
      return false;
    }
  }

  private startGoIosForward(device?: IosDevice): boolean {
    try {
      const args = ['forward', String(TRANSFER_PORT), String(TRANSFER_PORT)];
      if (device?.udid && device.udid !== 'usb-detected') {
        args.unshift('--udid', device.udid);
      }

      this.goIosProcess = spawn('ios', args, {
        stdio: 'ignore',
        detached: false,
      });

      this.goIosProcess.on('error', () => {
        this.goIosProcess = null;
      });

      return true;
    } catch {
      return false;
    }
  }

  async stopTunnel(): Promise<void> {
    if (this.iproxyProcess) {
      this.iproxyProcess.kill();
      this.iproxyProcess = null;
    }
    if (this.goIosProcess) {
      this.goIosProcess.kill();
      this.goIosProcess = null;
    }
  }

  async attach(): Promise<IosUsbBridgeStatus> {
    await this.detectTools();
    const devices = await this.listDevices();

    if (devices.length === 0) {
      return {
        available: false,
        device: null,
        tools: this.tools,
        tunnelActive: false,
        message: '未检测到 iOS 设备，请插线并信任此电脑',
      };
    }

    this.lastDevice = devices[0];
    const tunnelActive = await this.startTunnel(this.lastDevice);

    return {
      available: true,
      device: this.lastDevice,
      tools: this.tools,
      tunnelActive,
      message: tunnelActive
        ? 'iOS USB 已连接，WiFi 同步隧道已建立'
        : 'iOS USB 已连接，建议同时开启 WiFi 或安装 libimobiledevice',
    };
  }

  async detach(): Promise<void> {
    await this.stopTunnel();
    this.lastDevice = null;
  }

  getStatus(): IosUsbBridgeStatus {
    return {
      available: this.lastDevice != null,
      device: this.lastDevice,
      tools: this.tools,
      tunnelActive: this.iproxyProcess != null || this.goIosProcess != null,
      message: this.lastDevice ? 'iOS USB 活跃' : '无 iOS USB 连接',
    };
  }

  isActive(): boolean {
    return this.lastDevice != null;
  }
}
