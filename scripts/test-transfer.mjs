/**
 * PhotoMate TCP 传输链路模拟测试
 * 模拟手机向 PC 发送小文件，验证握手 + file_list + file_list_ack + file_chunk
 *
 * 运行:
 *   终端1: node scripts/test-transfer.mjs --server
 *   终端2: node scripts/test-transfer.mjs --client
 */
import net from 'net';
import crypto from 'crypto';

const PORT = 52889;
const CHUNK_SIZE = 256 * 1024;
const mode = process.argv[2] ?? '--server';

function encodeJson(obj) {
  return Buffer.from(`${JSON.stringify(obj)}\n`, 'utf8');
}

function encodeFileChunk(header, data) {
  const headerBytes = Buffer.from(JSON.stringify(header), 'utf8');
  const headerLen = Buffer.alloc(4);
  headerLen.writeUInt32BE(headerBytes.length, 0);
  return Buffer.concat([headerLen, headerBytes, data]);
}

if (mode === '--server') {
  const server = net.createServer((socket) => {
    console.log('📥 客户端已连接');
    let buffer = '';
    let receivingBinary = false;
    let receivedBytes = 0;
    let expectedSize = 0;
    const hash = crypto.createHash('md5');

    socket.on('data', (data) => {
      if (receivingBinary) {
        // 简化：整包当作文件数据
        receivedBytes += data.length;
        hash.update(data);
        if (receivedBytes >= expectedSize) {
          console.log(`✅ 文件接收完成: ${receivedBytes} bytes, MD5: ${hash.digest('hex').slice(0, 8)}...`);
          socket.write(
            encodeJson({
              type: 'transfer_complete',
              fileCount: 1,
              totalBytes: receivedBytes,
            }),
          );
          receivingBinary = false;
        }
        return;
      }

      buffer += data.toString();
      while (buffer.includes('\n')) {
        const idx = buffer.indexOf('\n');
        const line = buffer.slice(0, idx);
        buffer = buffer.slice(idx + 1);
        if (!line) continue;

        const msg = JSON.parse(line);
        console.log(`   ← ${msg.type}`);

        if (msg.type === 'handshake') {
          socket.write(
            encodeJson({
              type: 'handshake',
              version: 1,
              deviceId: 'test-pc',
              deviceName: 'TestPC',
              platform: 'windows',
              transferMode: 'wifi',
              capabilities: ['wifi', 'usb', 'resume', 'incremental'],
            }),
          );
        }

        if (msg.type === 'file_list') {
          const files = msg.files || [];
          socket.write(
            encodeJson({
              type: 'file_list_ack',
              skipIds: [],
              resumeOffsets: {},
              batchId: msg.batchId,
            }),
          );
          console.log(`   待接收 ${files.length} 个文件`);
        }

        if (msg.type === 'file_start') {
          expectedSize = msg.file?.size ?? 0;
          receivedBytes = 0;
          receivingBinary = true;
          console.log(`   开始接收: ${msg.file?.name} (${expectedSize} bytes)`);
        }
      }
    });
  });

  server.listen(PORT, '0.0.0.0', () => {
    console.log(`🖥️  测试服务端监听 TCP ${PORT}`);
    console.log('   另开终端: node scripts/test-transfer.mjs --client');
  });
} else {
  const testData = Buffer.alloc(512 * 1024, 0x42); // 512KB 测试数据
  const fileId = 'test-file-001';
  const fileHash = crypto.createHash('md5').update(testData).digest('hex');

  const socket = net.connect(PORT, '127.0.0.1', () => {
    console.log('📱 模拟客户端已连接');

    socket.write(
      encodeJson({
        type: 'handshake',
        version: 1,
        deviceId: 'test-phone',
        deviceName: 'TestPhone',
        platform: 'android',
        transferMode: 'wifi',
        capabilities: ['wifi'],
      }),
    );

    setTimeout(() => {
      socket.write(
        encodeJson({
          type: 'file_list',
          files: [
            {
              id: fileId,
              name: 'test_photo.jpg',
              path: '/mock/path',
              size: testData.length,
              mimeType: 'image/jpeg',
              hash: fileHash,
            },
          ],
          incremental: true,
          batchId: 'batch-001',
        }),
      );
    }, 100);

    setTimeout(() => {
      socket.write(
        encodeJson({
          type: 'file_start',
          file: {
            id: fileId,
            name: 'test_photo.jpg',
            size: testData.length,
            mimeType: 'image/jpeg',
            hash: fileHash,
          },
          resumeFrom: 0,
        }),
      );

      let offset = 0;
      while (offset < testData.length) {
        const len = Math.min(CHUNK_SIZE, testData.length - offset);
        const chunk = testData.slice(offset, offset + len);
        socket.write(
          encodeFileChunk(
            {
              type: 'file_chunk',
              fileId,
              offset,
              length: len,
              isLast: offset + len >= testData.length,
            },
            chunk,
          ),
        );
        offset += len;
      }
      console.log(`📤 已发送 ${testData.length} bytes`);
    }, 300);
  });

  socket.on('data', (data) => {
    const lines = data.toString().split('\n').filter(Boolean);
    for (const line of lines) {
      try {
        const msg = JSON.parse(line);
        console.log(`   → ${msg.type}`);
        if (msg.type === 'transfer_complete') {
          console.log('🎉 传输测试通过!');
          socket.destroy();
          process.exit(0);
        }
      } catch {
        // binary
      }
    }
  });

  socket.on('error', (e) => {
    console.error('连接失败:', e.message);
    console.log('请先运行: node scripts/test-transfer.mjs --server');
    process.exit(1);
  });
}
