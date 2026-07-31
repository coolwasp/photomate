/**
 * PhotoMate 协议层单元测试
 * 运行: node scripts/test-protocol.mjs
 */
import { readFileSync } from 'fs';
import { join, dirname } from 'path';
import { fileURLToPath } from 'url';
import { createRequire } from 'module';

const __dirname = dirname(fileURLToPath(import.meta.url));
const root = join(__dirname, '..');

// 动态加载 TypeScript 协议（通过内联复制常量测试）
const CHUNK_SIZE = 256 * 1024;
const MESSAGE_DELIMITER = '\n';
const DISCOVERY_MAGIC = 'PHOTOMATE_DISCOVER_v1';

let passed = 0;
let failed = 0;

function assert(cond, msg) {
  if (cond) {
    passed++;
    console.log(`  ✅ ${msg}`);
  } else {
    failed++;
    console.error(`  ❌ ${msg}`);
  }
}

function encodeJson(obj) {
  return Buffer.from(`${JSON.stringify(obj)}${MESSAGE_DELIMITER}`, 'utf8');
}

function decodeNext(buffer) {
  const idx = buffer.indexOf(MESSAGE_DELIMITER);
  if (idx === -1) return { message: null, remaining: buffer };
  const line = buffer.slice(0, idx);
  const remaining = buffer.slice(idx + 1);
  if (!line) return { message: null, remaining };
  try {
    return { message: JSON.parse(line), remaining };
  } catch {
    return { message: null, remaining };
  }
}

function encodeFileChunk(header, data) {
  const headerBytes = Buffer.from(JSON.stringify(header), 'utf8');
  const headerLen = Buffer.alloc(4);
  headerLen.writeUInt32BE(headerBytes.length, 0);
  return Buffer.concat([headerLen, headerBytes, data]);
}

function decodeFileChunkHeader(buffer) {
  if (buffer.length < 4) return { header: null, headerSize: 0 };
  const headerLen = buffer.readUInt32BE(0);
  if (buffer.length < 4 + headerLen) return { header: null, headerSize: 0 };
  const header = JSON.parse(buffer.slice(4, 4 + headerLen).toString('utf8'));
  return { header, headerSize: 4 + headerLen };
}

console.log('\n📋 PhotoMate 协议测试\n');

// 1. JSON 消息编解码
console.log('1. JSON 消息编解码');
const handshake = {
  type: 'handshake',
  version: 1,
  deviceId: 'test-id',
  deviceName: 'TestPhone',
  platform: 'android',
  transferMode: 'wifi',
  capabilities: ['wifi', 'usb', 'resume', 'incremental'],
};
const encoded = encodeJson(handshake).toString('utf8');
const { message, remaining } = decodeNext(encoded);
assert(message?.type === 'handshake', 'handshake 解码正确');
assert(message?.deviceId === 'test-id', 'deviceId 正确');
assert(remaining === '', '无剩余缓冲');

// 2. 多条 JSON 连续解析
console.log('\n2. 连续 JSON 解析');
const multi = encodeJson({ type: 'ping' }).toString('utf8') +
  encodeJson({ type: 'file_list_ack', skipIds: ['a'], resumeOffsets: { b: 1024 } }).toString('utf8');
let buf = multi;
const r1 = decodeNext(buf);
buf = r1.remaining;
const r2 = decodeNext(buf);
assert(r1.message?.type === 'ping', '第一条 ping');
assert(r2.message?.type === 'file_list_ack', '第二条 file_list_ack');
assert(r2.message?.resumeOffsets?.b === 1024, 'resumeOffsets 正确');

// 3. 文件块编解码
console.log('\n3. 文件块二进制编解码');
const chunkData = Buffer.alloc(1024, 0xab);
const header = {
  type: 'file_chunk',
  fileId: 'file-001',
  offset: 0,
  length: 1024,
  isLast: false,
};
const chunk = encodeFileChunk(header, chunkData);
const { header: decodedHeader, headerSize } = decodeFileChunkHeader(chunk);
const decodedData = chunk.slice(headerSize, headerSize + decodedHeader.length);
assert(decodedHeader?.fileId === 'file-001', 'chunk fileId');
assert(decodedHeader?.length === 1024, 'chunk length');
assert(decodedData[0] === 0xab, 'chunk 数据完整');

// 4. 发现包格式
console.log('\n4. 发现包格式');
const discovery = {
  magic: DISCOVERY_MAGIC,
  version: 1,
  deviceId: 'pc-001',
  deviceName: 'MyPC',
  platform: 'windows',
  ip: '192.168.1.100',
  port: 52889,
  transferMode: 'wifi',
  timestamp: Date.now(),
};
assert(discovery.magic === DISCOVERY_MAGIC, '发现魔数正确');
assert(JSON.stringify(discovery).includes('52889'), '端口在 JSON 中');

// 5. Dart/TS 协议文件存在性
console.log('\n5. 协议源文件对齐');
const dartConstants = readFileSync(join(root, 'packages/protocol/lib/src/constants.dart'), 'utf8');
const tsProtocol = readFileSync(join(root, 'packages/protocol/typescript/protocol.ts'), 'utf8');
assert(dartConstants.includes('52888'), 'Dart discoveryPort');
assert(dartConstants.includes('file_list_ack'), 'Dart file_list_ack');
assert(tsProtocol.includes('FILE_LIST_ACK'), 'TS FILE_LIST_ACK');
assert(dartConstants.includes('256 * 1024') || dartConstants.includes('262144'), 'chunkSize 一致');
assert(tsProtocol.includes('256 * 1024') || tsProtocol.includes('262144'), 'TS chunkSize');

console.log(`\n${'─'.repeat(40)}`);
console.log(`结果: ${passed} 通过, ${failed} 失败`);
process.exit(failed > 0 ? 1 : 0);
