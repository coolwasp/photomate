/**
 * PhotoMate v2 批量传图全生命周期测试（对接运行中的 PhotoMate.exe）
 *
 * 用法:
 *   1. 先启动 desktop-go/PhotoMate.exe
 *   2. node scripts/test-v2-lifecycle.mjs
 *   3. 可选: node scripts/test-v2-lifecycle.mjs --host 192.168.2.110
 */
import net from 'net';
import crypto from 'crypto';

const HOST = process.argv.includes('--host')
  ? process.argv[process.argv.indexOf('--host') + 1]
  : '127.0.0.1';
const SIGNAL = 52889;
const DATA = 52892;

const MSG = {
  handshakeReq: 0x0101,
  handshakeRsp: 0x0102,
  batchInit: 0x0201,
  batchInitAck: 0x0202,
  chunkAck: 0x0301,
  fileComplete: 0x0302,
  batchComplete: 0x0303,
  progress: 0x0401,
  dataChunk: 0x1001,
};

let passed = 0;
let failed = 0;

function ok(cond, msg) {
  if (cond) {
    passed++;
    console.log(`  ✅ ${msg}`);
  } else {
    failed++;
    console.error(`  ❌ ${msg}`);
  }
}

function encodeFrame(type, payload) {
  const body = payload ?? Buffer.alloc(0);
  const hdr = Buffer.alloc(6);
  hdr.writeUInt32BE(body.length, 0);
  hdr.writeUInt16BE(type, 4);
  return Buffer.concat([hdr, body]);
}

function decodeNext(buf) {
  if (buf.length < 6) return { frame: null, rest: buf };
  const len = buf.readUInt32BE(0);
  const type = buf.readUInt16BE(4);
  if (buf.length < 6 + len) return { frame: null, rest: buf };
  const payload = buf.subarray(6, 6 + len);
  return { frame: { type, payload }, rest: buf.subarray(6 + len) };
}

function connect(host, port) {
  return new Promise((resolve, reject) => {
    const s = net.connect({ host, port }, () => resolve(s));
    s.on('error', reject);
    s.setTimeout(8000);
  });
}

function readFrames(socket, onFrame, ms = 15000) {
  let buf = Buffer.alloc(0);
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('read timeout')), ms);
    socket.on('data', (chunk) => {
      buf = Buffer.concat([buf, chunk]);
      while (true) {
        const { frame, rest } = decodeNext(buf);
        buf = rest;
        if (!frame) break;
        onFrame(frame);
      }
    });
    socket.on('close', () => {
      clearTimeout(timer);
      resolve();
    });
    socket.on('error', (e) => {
      clearTimeout(timer);
      reject(e);
    });
  });
}

function idToBytes(id) {
  return crypto.createHash('sha256').update(id).digest().subarray(0, 16);
}

function buildDataChunk(batchId, fileId, index, data) {
  const hash = crypto.createHash('sha256').update(data).digest();
  const header = Buffer.alloc(16 + 16 + 4 + 32);
  idToBytes(batchId).copy(header, 0);
  idToBytes(fileId).copy(header, 16);
  header.writeUInt32BE(index, 32);
  hash.copy(header, 36);
  return encodeFrame(MSG.dataChunk, Buffer.concat([header, data]));
}

async function scenarioFullTransfer() {
  console.log('\n📦 场景 1：新文件 → 数据通道分片 → 完成');
  const batchId = `v2test-${Date.now()}`;
  const fileId = 'v2-test-file-001';
  const data = Buffer.from('photomate-v2-external-lifecycle-test');
  const sha256 = crypto.createHash('sha256').update(data).digest('hex');

  const sig = await connect(HOST, SIGNAL);
  const inbox = [];
  const reader = readFrames(sig, (f) => inbox.push(f));

  sig.write(
    encodeFrame(
      MSG.handshakeReq,
      Buffer.from(
        JSON.stringify({
          protocolVersion: 2,
          deviceId: 'v2test-phone',
          deviceName: 'V2TestPhone',
          platform: 'android',
          sessionId: `sess-${Date.now()}`,
          networkType: 'wifi',
          freeBytes: 0,
        }),
      ),
    ),
  );

  await waitFor(inbox, MSG.handshakeRsp, 5000);
  const rsp = JSON.parse(inbox.find((f) => f.type === MSG.handshakeRsp).payload.toString());
  ok(!!rsp.sessionToken, 'handshakeRsp.sessionToken');

  sig.write(
    encodeFrame(
      MSG.batchInit,
      Buffer.from(
        JSON.stringify({
          batchId,
          fileCount: 1,
          totalBytes: data.length,
          overwrite: false,
          files: [
            {
              fileId,
              name: 'v2test.jpg',
              size: data.length,
              mimeType: 'image/jpeg',
              sha256,
              chunkSize: 65536,
              chunkCount: 1,
            },
          ],
        }),
      ),
    ),
  );

  await waitFor(inbox, MSG.batchInitAck, 5000);
  const ack = JSON.parse(inbox.find((f) => f.type === MSG.batchInitAck).payload.toString());
  ok(ack.accepted === true, 'batchInitAck.accepted');
  ok((ack.skipFileIds ?? []).length === 0, 'batchInitAck 无 skip');

  const dataSock = await connect(HOST, DATA);
  dataSock.write(
    encodeFrame(
      MSG.handshakeReq,
      Buffer.from(JSON.stringify({ sessionToken: rsp.sessionToken })),
    ),
  );
  dataSock.write(buildDataChunk(batchId, fileId, 0, data));

  await waitFor(inbox, MSG.chunkAck, 10000);
  await waitFor(inbox, MSG.fileComplete, 15000);
  await waitFor(inbox, MSG.batchComplete, 15000);
  const done = JSON.parse(
    inbox.filter((f) => f.type === MSG.batchComplete).pop().payload.toString(),
  );
  ok(done.successCount + done.skipCount >= 1, 'batchComplete 汇总');

  dataSock.destroy();
  sig.destroy();
  try {
    await reader;
  } catch {
    /* closed */
  }
}

async function scenarioSkipAll() {
  console.log('\n⏭️  场景 2：重复文件 → 全部秒传 → batchComplete');
  const batchId = `v2skip-${Date.now()}`;
  const fileId = 'v2-test-file-001';
  const data = Buffer.from('photomate-v2-external-lifecycle-test');
  const sha256 = crypto.createHash('sha256').update(data).digest('hex');

  const sig = await connect(HOST, SIGNAL);
  const inbox = [];
  readFrames(sig, (f) => inbox.push(f));

  sig.write(
    encodeFrame(
      MSG.handshakeReq,
      Buffer.from(
        JSON.stringify({
          protocolVersion: 2,
          deviceId: 'v2test-phone',
          deviceName: 'V2TestPhone',
          platform: 'android',
          sessionId: `sess-skip-${Date.now()}`,
          networkType: 'wifi',
          freeBytes: 0,
        }),
      ),
    ),
  );
  await waitFor(inbox, MSG.handshakeRsp, 5000);

  sig.write(
    encodeFrame(
      MSG.batchInit,
      Buffer.from(
        JSON.stringify({
          batchId,
          fileCount: 1,
          totalBytes: data.length,
          overwrite: false,
          files: [
            {
              fileId,
              name: 'v2test.jpg',
              size: data.length,
              mimeType: 'image/jpeg',
              sha256,
              chunkSize: 65536,
              chunkCount: 1,
            },
          ],
        }),
      ),
    ),
  );

  await waitFor(inbox, MSG.batchInitAck, 5000);
  const ack = JSON.parse(inbox.find((f) => f.type === MSG.batchInitAck).payload.toString());
  ok((ack.skipFileIds ?? []).length === 1, 'batchInitAck skip=1');

  await waitFor(inbox, MSG.batchComplete, 5000);
  const done = JSON.parse(
    inbox.filter((f) => f.type === MSG.batchComplete).pop().payload.toString(),
  );
  ok(done.skipCount === 1, 'batchComplete.skipCount=1');

  sig.destroy();
}

async function waitFor(inbox, type, ms) {
  const start = Date.now();
  while (Date.now() - start < ms) {
    if (inbox.some((f) => f.type === type)) return;
    await sleep(20);
  }
  throw new Error(`timeout waiting 0x${type.toString(16)}`);
}

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

console.log(`\n🔬 PhotoMate v2 全生命周期测试 → ${HOST}:${SIGNAL}/${DATA}`);

try {
  await scenarioFullTransfer();
  await scenarioSkipAll();
} catch (e) {
  failed++;
  console.error('\n❌ 测试失败:', e.message);
  console.error('   请确认 PhotoMate.exe 已启动且端口可访问');
  process.exit(1);
}

console.log(`\n${'─'.repeat(40)}`);
console.log(`结果: ${passed} 通过, ${failed} 失败`);
process.exit(failed > 0 ? 1 : 0);
