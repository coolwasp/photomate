import { createWriteStream, type WriteStream } from 'fs';
import { Transform } from 'stream';
import { decodeFileChunkHeader } from '../../../packages/protocol/typescript/codec';
import type { FileChunkHeader } from '../../../packages/protocol/typescript/protocol';

export interface FileChunkProgress {
  header: FileChunkHeader;
  receivedBytes: number;
  isLast: boolean;
}

export interface FileChunkParserOptions {
  fileId: string;
  onChunk?: (progress: FileChunkProgress) => void;
}

/**
 * 协议块解析 Transform：带帧二进制 → 裸文件字节流
 * 配合 writeStream.pipe 使用，由 Node 自动背压。
 */
export class FileChunkParser extends Transform {
  private carry = Buffer.alloc(0);
  private ended = false;

  constructor(private readonly options: FileChunkParserOptions) {
    super();
  }

  _transform(chunk: Buffer, _encoding: BufferEncoding, callback: (error?: Error | null) => void): void {
    if (this.ended) {
      callback();
      return;
    }

    try {
      this.carry = Buffer.concat([this.carry, chunk]);

      while (this.carry.length > 0) {
        const { header, headerSize } = decodeFileChunkHeader(this.carry);
        if (!header || headerSize === 0) break;

        const dataEnd = headerSize + header.length;
        if (this.carry.length < dataEnd) break;

        if (header.fileId !== this.options.fileId) {
          callback(new Error(`文件块 ID 不匹配: ${header.fileId}`));
          return;
        }

        const payload = this.carry.subarray(headerSize, dataEnd);
        this.carry = this.carry.subarray(dataEnd);

        this.options.onChunk?.({
          header,
          receivedBytes: header.offset + header.length,
          isLast: header.isLast,
        });

        this.push(payload);

        if (header.isLast) {
          this.ended = true;
          callback();
          queueMicrotask(() => this.end());
          return;
        }
      }

      callback();
    } catch (err) {
      callback(err instanceof Error ? err : new Error(String(err)));
    }
  }

  _flush(callback: (error?: Error | null) => void): void {
    if (this.carry.length > 0 && !this.ended) {
      callback(new Error(`文件块不完整，残留 ${this.carry.length} 字节`));
      return;
    }
    callback();
  }
}

export interface FileReceivePipeOptions {
  savePath: string;
  resumeFrom: number;
  highWaterMark?: number;
}

export interface FileReceivePipe {
  parser: FileChunkParser;
  writeStream: WriteStream;
  abort: () => void;
}

/** Socket 字节流 → 块解析 → fs 可写流（pipe 链） */
export function createFileReceivePipe(options: FileReceivePipeOptions & FileChunkParserOptions): FileReceivePipe {
  const flags = options.resumeFrom > 0 ? 'r+' : 'w';
  const writeStream = createWriteStream(options.savePath, {
    flags,
    highWaterMark: options.highWaterMark ?? 256 * 1024,
    start: options.resumeFrom > 0 ? options.resumeFrom : undefined,
  });

  const parser = new FileChunkParser({
    fileId: options.fileId,
    onChunk: options.onChunk,
  });

  parser.pipe(writeStream);

  const abort = () => {
    parser.destroy();
    writeStream.destroy();
  };

  return { parser, writeStream, abort };
}
