import dgram from 'dgram';
import {
  DISCOVERY_PORT,
  DISCOVERY_INTERVAL_MS,
  TRANSFER_PORT,
  type TransferMode,
} from '../../../packages/protocol/typescript/protocol';
import {
  createDiscoveryPacket,
  parseDiscoveryPacket,
} from '../../../packages/protocol/typescript/codec';

export interface DeviceInfo {
  deviceId: string;
  deviceName: string;
  platform: string;
  ip: string;
  port: number;
  transferMode: string;
  lastSeen: number;
}

interface DiscoveryOptions {
  deviceId: string;
  deviceName: string;
  platform: string;
  getIp: () => string;
  getBroadcastIps?: () => string[];
  getTransferMode: () => TransferMode;
  onDeviceFound: (device: DeviceInfo) => void;
  onDeviceLost?: (deviceId: string) => void;
}

export class DiscoveryService {
  private socket: dgram.Socket | null = null;
  private broadcastTimer: NodeJS.Timeout | null = null;
  private staleTimer: NodeJS.Timeout | null = null;
  private options: DiscoveryOptions;
  private knownDevices = new Map<string, DeviceInfo>();
  private stopped = false;
  private static readonly STALE_MS = 45000;

  constructor(options: DiscoveryOptions) {
    this.options = options;
  }

  async start(): Promise<void> {
    this.stopped = false;
    this.socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });

    this.socket.on('message', (msg, rinfo) => {
      if (this.stopped) return;
      const packet = parseDiscoveryPacket(msg.toString());
      if (!packet || packet.deviceId === this.options.deviceId) return;
      if (!['android', 'ios'].includes(packet.platform)) return;

      const device: DeviceInfo = {
        deviceId: packet.deviceId,
        deviceName: packet.deviceName,
        platform: packet.platform,
        ip: packet.ip || rinfo.address,
        port: packet.port,
        transferMode: packet.transferMode,
        lastSeen: Date.now(),
      };

      this.knownDevices.set(device.deviceId, device);
      this.options.onDeviceFound(device);

      // 单播回复：帮助手机端在 WiFi 广播不可达时也能发现电脑
      if (rinfo && typeof rinfo.address === 'string') {
        this.unicastDiscovery(rinfo.address);
      }
    });

    this.socket.on('error', (err) => {
      if (this.stopped) return;
      console.warn('[discovery] socket error:', err.message);
    });

    await new Promise<void>((resolve, reject) => {
      const socket = this.socket!;
      const onError = (err: Error) => {
        socket.off('error', onError);
        reject(err);
      };
      socket.once('error', onError);
      socket.bind(DISCOVERY_PORT, () => {
        socket.off('error', onError);
        socket.setBroadcast(true);
        resolve();
      });
    });

    this.broadcastTimer = setInterval(() => this.broadcast(), DISCOVERY_INTERVAL_MS);
    this.staleTimer = setInterval(() => this.pruneStaleDevices(), 10000);
    this.broadcast();
  }

  private pruneStaleDevices(): void {
    if (this.stopped) return;

    const now = Date.now();
    for (const [deviceId, device] of this.knownDevices) {
      if (now - device.lastSeen > DiscoveryService.STALE_MS) {
        this.knownDevices.delete(deviceId);
        this.options.onDeviceLost?.(deviceId);
      }
    }
  }

  private broadcast(): void {
    if (this.stopped) return;

    const socket = this.socket;
    if (!socket) return;

    const mode = this.options.getTransferMode();
    const targets = this.buildBroadcastTargets(mode);

    for (const { ip, transferMode } of targets) {
      this.sendDiscoveryPacket(socket, '255.255.255.255', ip, transferMode);
    }
  }

  /** 向指定手机 IP 单播电脑发现包 */
  private unicastDiscovery(targetIp: string): void {
    const socket = this.socket;
    if (!socket || this.stopped) return;

    const mode = this.options.getTransferMode();
    this.sendDiscoveryPacket(socket, targetIp, this.options.getIp(), mode);
  }

  private sendDiscoveryPacket(
    socket: dgram.Socket,
    targetHost: string,
    sourceIp: string,
    transferMode: TransferMode,
  ): void {
    const packet = createDiscoveryPacket(
      this.options.deviceId,
      this.options.deviceName,
      this.options.platform,
      sourceIp,
      TRANSFER_PORT,
      transferMode,
    );
    try {
      socket.send(
        Buffer.from(JSON.stringify(packet)),
        DISCOVERY_PORT,
        targetHost,
        (err) => {
          if (err && !this.stopped && err.message !== 'Not running') {
            console.warn('[discovery] send failed:', err.message);
          }
        },
      );
    } catch {
      // socket already closed during shutdown
    }
  }

  /** 构建去重后的广播目标列表 */
  private buildBroadcastTargets(
    mode: TransferMode,
  ): Array<{ ip: string; transferMode: TransferMode }> {
    const seen = new Set<string>();
    const targets: Array<{ ip: string; transferMode: TransferMode }> = [];

    const add = (ip: string, transferMode: TransferMode) => {
      const key = `${ip}:${transferMode}`;
      if (seen.has(key)) return;
      seen.add(key);
      targets.push({ ip, transferMode });
    };

    if (mode === 'usb') {
      add('127.0.0.1', 'usb');
      for (const ip of this.options.getBroadcastIps?.() ?? []) {
        if (ip !== '127.0.0.1') add(ip, 'usb');
      }
    }

    add(this.options.getIp(), mode === 'usb' ? 'usb' : 'wifi');
    return targets;
  }

  getDevices(): DeviceInfo[] {
    return Array.from(this.knownDevices.values());
  }

  stop(): void {
    if (this.stopped) return;
    this.stopped = true;

    if (this.broadcastTimer) {
      clearInterval(this.broadcastTimer);
      this.broadcastTimer = null;
    }

    if (this.staleTimer) {
      clearInterval(this.staleTimer);
      this.staleTimer = null;
    }

    const socket = this.socket;
    this.socket = null;
    if (!socket) return;

    socket.removeAllListeners();
    try {
      socket.close();
    } catch {
      // already closed
    }
  }
}
