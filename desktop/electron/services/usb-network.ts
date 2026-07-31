import { networkInterfaces } from 'os';

/**
 * 扫描 Apple USB / RNDIS 虚拟网卡 IP
 * iPhone 信任电脑后，部分系统会出现可路由的 USB 网络接口
 */
export function getAppleUsbNetworkIps(): string[] {
  const ips: string[] = [];
  const nets = networkInterfaces();

  for (const [name, addrs] of Object.entries(nets)) {
    const lower = name.toLowerCase();
    const isAppleUsb =
      lower.includes('apple') ||
      lower.includes('iphone') ||
      lower.includes('ipad') ||
      lower.includes('rndis') ||
      lower.includes('mobile device');

    if (!isAppleUsb || !addrs) continue;

    for (const addr of addrs) {
      if (addr.family === 'IPv4' && !addr.internal) {
        ips.push(addr.address);
      }
    }
  }

  return ips;
}

export function getAllLocalIps(): string[] {
  const ips = new Set<string>();
  const nets = networkInterfaces();

  for (const addrs of Object.values(nets)) {
    if (!addrs) continue;
    for (const addr of addrs) {
      if (addr.family === 'IPv4' && !addr.internal) {
        ips.add(addr.address);
      }
    }
  }

  return Array.from(ips);
}
