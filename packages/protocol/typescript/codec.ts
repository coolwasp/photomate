import {
  CHUNK_SIZE,
  DISCOVERY_MAGIC,
  MESSAGE_DELIMITER,
  MessageType,
  type DiscoveryPacket,
  type FileChunkHeader,
  type FileMeta,
} from './protocol';

export function encodeJson(obj: Record<string, unknown>): Buffer {
  return Buffer.from(`${JSON.stringify(obj)}${MESSAGE_DELIMITER}`, 'utf8');
}

export function decodeNext(buffer: string): {
  message: Record<string, unknown> | null;
  remaining: string;
} {
  const idx = buffer.indexOf(MESSAGE_DELIMITER);
  if (idx === -1) return { message: null, remaining: buffer };

  const line = buffer.slice(0, idx);
  const remaining = buffer.slice(idx + 1);
  if (!line) return { message: null, remaining };

  try {
    return { message: JSON.parse(line) as Record<string, unknown>, remaining };
  } catch {
    return { message: null, remaining };
  }
}

export function encodeFileChunk(header: FileChunkHeader, data: Buffer): Buffer {
  const headerBytes = Buffer.from(JSON.stringify(header), 'utf8');
  const headerLen = Buffer.alloc(4);
  headerLen.writeUInt32BE(headerBytes.length, 0);
  return Buffer.concat([headerLen, headerBytes, data]);
}

export function decodeFileChunkHeader(buffer: Buffer): {
  header: FileChunkHeader | null;
  headerSize: number;
} {
  if (buffer.length < 4) return { header: null, headerSize: 0 };

  const headerLen = buffer.readUInt32BE(0);
  if (buffer.length < 4 + headerLen) return { header: null, headerSize: 0 };

  const headerJson = buffer.slice(4, 4 + headerLen).toString('utf8');
  const header = JSON.parse(headerJson) as FileChunkHeader;
  return { header, headerSize: 4 + headerLen };
}

export function createDiscoveryPacket(
  deviceId: string,
  deviceName: string,
  platform: string,
  ip: string,
  port: number,
  transferMode: 'wifi' | 'usb' | 'auto' = 'wifi',
): DiscoveryPacket {
  return {
    magic: DISCOVERY_MAGIC,
    version: 1,
    deviceId,
    deviceName,
    platform,
    ip,
    port,
    transferMode,
    timestamp: Date.now(),
    online: true,
  };
}

export function parseDiscoveryPacket(data: string): DiscoveryPacket | null {
  try {
    const json = JSON.parse(data) as DiscoveryPacket;
    if (json.magic !== DISCOVERY_MAGIC) return null;
    return json;
  } catch {
    return null;
  }
}

export function buildFileChunkHeader(
  fileId: string,
  offset: number,
  length: number,
  isLast: boolean,
): FileChunkHeader {
  return {
    type: MessageType.FILE_CHUNK,
    fileId,
    offset,
    length,
    isLast,
  };
}

export { CHUNK_SIZE, type FileMeta };
