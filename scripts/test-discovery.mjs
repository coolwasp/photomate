/**
 * PhotoMate UDP 设备发现联调测试
 * 运行: node scripts/test-discovery.mjs [--listen|--broadcast]
 *
 * --listen   监听 52888 端口，等待发现包（模拟手机）
 * --broadcast 广播发现包（模拟 PC/手机）
 */
import dgram from 'dgram';

const DISCOVERY_PORT = 52888;
const DISCOVERY_MAGIC = 'PHOTOMATE_DISCOVER_v1';
const mode = process.argv[2] ?? '--listen';

function createPacket(role) {
  return JSON.stringify({
    magic: DISCOVERY_MAGIC,
    version: 1,
    deviceId: `test-${role}-${Date.now()}`,
    deviceName: role === 'pc' ? '测试电脑' : '测试手机',
    platform: role === 'pc' ? 'windows' : 'android',
    ip: role === 'pc' ? '192.168.1.100' : '192.168.1.101',
    port: 52889,
    transferMode: 'wifi',
    timestamp: Date.now(),
  });
}

if (mode === '--broadcast') {
  const socket = dgram.createSocket('udp4');
  socket.bind(() => {
    socket.setBroadcast(true);
    const msg = Buffer.from(createPacket('pc'));
    console.log('📡 开始广播 PC 发现包 (Ctrl+C 停止)...');
    const timer = setInterval(() => {
      socket.send(msg, DISCOVERY_PORT, '255.255.255.255');
      process.stdout.write('.');
    }, 2000);
    process.on('SIGINT', () => {
      clearInterval(timer);
      socket.close();
      console.log('\n已停止');
      process.exit(0);
    });
  });
} else {
  const socket = dgram.createSocket({ type: 'udp4', reuseAddr: true });
  socket.on('message', (msg, rinfo) => {
    try {
      const packet = JSON.parse(msg.toString());
      if (packet.magic !== DISCOVERY_MAGIC) return;
      console.log(`DISCOVERY_OK from ${rinfo.address}:${rinfo.port}`);
      console.log(`  device: ${packet.deviceName} (${packet.platform})`);
      console.log(`  ip: ${packet.ip}:${packet.port} mode: ${packet.transferMode}`);
    } catch (e) {
      console.error('解析失败:', e.message);
    }
  });

  socket.bind(DISCOVERY_PORT, () => {
    console.log(`👂 监听 UDP ${DISCOVERY_PORT}，等待发现包...`);
    console.log('   另开终端运行: node scripts/test-discovery.mjs --broadcast');
  });
}
