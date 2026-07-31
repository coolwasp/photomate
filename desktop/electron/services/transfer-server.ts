import {
  existsSync,
  mkdirSync,
  readFileSync,
  writeFileSync,
  openSync,
  closeSync,
  fsyncSync,
  statSync,
  renameSync,
  unlinkSync,
} from 'fs';
import { join, dirname, basename } from 'path';
import { createServer, Server, Socket } from 'net';
import {
  TRANSFER_PORT,
  MessageType,
  type FileMeta,
  type TransferProgressMessage,
} from '../../../packages/protocol/typescript/protocol';
import { encodeJson } from '../../../packages/protocol/typescript/codec';
import type { ArchiveService } from './archive';
import type { SyncIndexService } from './sync-index';
import { TransferLogger } from '../utils/transfer-logger';
import { createFileReceivePipe, type FileReceivePipe, type FileChunkProgress } from './file-chunk-pipe';

interface TransferServerOptions {
  deviceId: string;
  deviceName: string;
  platform: string;
  archiveService: ArchiveService;
  syncIndex: SyncIndexService;
  getTransferMode: () => 'wifi' | 'usb' | 'auto';
  onProgress: (progress: TransferProgressMessage & BatchProgressMeta) => void;
  onTransferStart?: (info: { filesTotal: number; totalBytes: number }) => void;
  onFileComplete: (file: FileMeta & { savedPath: string }) => void;
  onTransferComplete: (summary: { fileCount: number; totalBytes: number }) => void;
  onTransferCancelled?: (payload: {
    reason: string;
    deviceId?: string;
    deviceName?: string;
  }) => void;
  onDeviceConnected: (device: Record<string, unknown>) => void;
  onDeviceDisconnected?: (payload: {
    deviceId: string;
    deviceName?: string;
    connectedClients: number;
  }) => void;
}

interface BatchProgressMeta {
  filesCompleted?: number;
  filesTotal?: number;
  currentFileName?: string;
}

interface ActiveTransfer {
  fileId: string;
  fileName: string;
  fileHash?: string;
  totalSize: number;
  transferredBytes: number;
  savePath: string;
  partPath: string;
  pipe: FileReceivePipe;
}

interface ResumeState {
  [fileId: string]: {
    offset: number;
    savePath: string;
    hash?: string;
    size: number;
  };
}

interface ActiveBatchSnapshot {
  batchId: string | null;
  batchExpectedCount: number;
  batchCompleted: number;
  batchBytesExpected: number;
  batchBytesCompleted: number;
  batchTotalBytes: number;
  completedFileIds: string[];
  pendingFiles: FileMeta[];
}

function emptyActiveBatch(): ActiveBatchSnapshot {
  return {
    batchId: null,
    batchExpectedCount: 0,
    batchCompleted: 0,
    batchBytesExpected: 0,
    batchBytesCompleted: 0,
    batchTotalBytes: 0,
    completedFileIds: [],
    pendingFiles: [],
  };
}

/** 单连接状态机：统一 Buffer 处理 JSON 与二进制 */
class ClientHandler {
  private buffer = Buffer.alloc(0);
  private receivingBinary = false;
  private activeTransfer: ActiveTransfer | null = null;
  private pendingFiles: FileMeta[] = [];
  private batchId: string | null = null;
  private batchFileCount = 0;
  private batchExpectedCount = 0;
  private batchTotalBytes = 0;
  private batchCompleted = 0;
  private archiveNotified = false;
  private batchBytesExpected = 0;
  private batchBytesCompleted = 0;
  private currentFileName = '';
  private lastProgressSentAt = 0;
  private pendingProgress: (TransferProgressMessage & BatchProgressMeta) | null = null;
  private progressFlushTimer: ReturnType<typeof setTimeout> | null = null;
  private fileReceiveTimer: ReturnType<typeof setTimeout> | null = null;
  private static readonly FILE_RECEIVE_TIMEOUT_MIN_MS = 120_000;
  private static readonly FILE_RECEIVE_TIMEOUT_MAX_MS = 30 * 60_000;
  private lastChunkLogAt = 0;
  private chunksReceived = 0;
  private diskFlushInProgress = false;
  private sawTransferTraffic = false;
  private mobileDeviceId: string | null = null;
  private mobileDeviceName: string | null = null;
  private completedFileIds: string[] = [];
  private transferCancelNotified = false;

  constructor(
    private socket: Socket,
    private server: TransferServer,
    private clientId: string,
  ) {}

  isBusy(): boolean {
    return this.receivingBinary || this.activeTransfer != null || this.diskFlushInProgress;
  }

  getMobileDeviceId(): string | null {
    return this.mobileDeviceId;
  }

  destroyConnection(): void {
    try {
      this.socket.destroy();
    } catch {
      // ignore
    }
  }

  private closeStaleConnectionsForSameDevice(): void {
    if (!this.mobileDeviceId) return;
    for (const [clientId, handler] of this.server.handlers) {
      if (clientId === this.clientId) continue;
      if (handler.getMobileDeviceId() === this.mobileDeviceId) {
        TransferLogger.info('RECV', '关闭同设备旧连接', {
          clientId,
          deviceId: this.mobileDeviceId,
        });
        handler.destroyConnection();
      }
    }
  }

  private resumeKey(fileId: string): string {
    return this.mobileDeviceId ? `${this.mobileDeviceId}:${fileId}` : fileId;
  }

  private getResumeState(fileId: string): ResumeState[string] | undefined {
    const key = this.resumeKey(fileId);
    return (
      this.server.resumeState[key] ??
      (this.mobileDeviceId ? this.server.resumeState[fileId] : undefined)
    );
  }

  private setResumeState(fileId: string, value: ResumeState[string]): void {
    this.server.resumeState[this.resumeKey(fileId)] = value;
    if (this.mobileDeviceId && this.server.resumeState[fileId]) {
      delete this.server.resumeState[fileId];
    }
    this.server.scheduleSaveResumeState();
  }

  private deleteResumeState(fileId: string): void {
    delete this.server.resumeState[this.resumeKey(fileId)];
    if (this.mobileDeviceId) {
      delete this.server.resumeState[fileId];
    }
    this.server.scheduleSaveResumeState();
  }

  private partPathFor(savePath: string): string {
    return `${savePath}.part`;
  }

  private promotePartToFinal(partPath: string, savePath: string): void {
    if (!existsSync(partPath)) return;
    if (existsSync(savePath)) {
      unlinkSync(savePath);
    }
    renameSync(partPath, savePath);
  }

  private migrateLegacyPartialToPart(savePath: string, fileSize: number): number {
    const partPath = this.partPathFor(savePath);
    if (existsSync(partPath) || !existsSync(savePath) || fileSize <= 0) {
      return 0;
    }
    const stat = statSync(savePath);
    if (stat.size <= 0 || stat.size >= fileSize) {
      return 0;
    }
    renameSync(savePath, partPath);
    TransferLogger.info('RECV', '迁移旧版未完成文件到 .part', {
      savePath,
      partPath,
      size: stat.size,
    });
    return stat.size;
  }

  onData(data: Buffer): void {
    if (data.length > 0) {
      this.sawTransferTraffic = true;
    }

    if (this.receivingBinary && this.activeTransfer?.pipe) {
      this.activeTransfer.pipe.parser.write(data, (err) => {
        if (err) {
          this.sendError(`接收文件块失败: ${err.message}`, this.activeTransfer?.fileId);
          this.abortActiveTransfer(err.message);
        }
      });
      return;
    }

    this.buffer = Buffer.concat([this.buffer, data]);
    this.processBuffer();
  }

  private feedParserFromBuffer(): void {
    const parser = this.activeTransfer?.pipe?.parser;
    if (!parser || this.buffer.length === 0) return;
    const pending = this.buffer;
    this.buffer = Buffer.alloc(0);
    parser.write(pending, (err) => {
      if (err) {
        this.sendError(`接收文件块失败: ${err.message}`, this.activeTransfer?.fileId);
        this.abortActiveTransfer(err.message);
      }
    });
  }

  private processBuffer(): void {
    while (this.buffer.length > 0) {
      if (this.receivingBinary) {
        if (!this.activeTransfer?.pipe) {
          TransferLogger.warn('RECV', '二进制模式但无 pipe，回退 JSON 解析', {
            bufferBytes: this.buffer.length,
          });
          this.receivingBinary = false;
          continue;
        }
        this.feedParserFromBuffer();
        break;
      } else {
        const newlineIdx = this.buffer.indexOf(0x0a);
        if (newlineIdx === -1) break;

        const lineBuf = this.buffer.subarray(0, newlineIdx);
        this.buffer = this.buffer.subarray(newlineIdx + 1);

        if (lineBuf.length === 0) continue;

        try {
          const message = JSON.parse(lineBuf.toString('utf8')) as Record<string, unknown>;
          this.handleJsonMessage(message);
        } catch {
          // 跳过无效 JSON 行
        }
      }
    }
  }

  private handleJsonMessage(message: Record<string, unknown>): void {
    const type = message.type as string;
    if (type !== MessageType.PING) {
      this.sawTransferTraffic = true;
    }

    switch (type) {
      case MessageType.HANDSHAKE:
        this.mobileDeviceId = String(message.deviceId ?? '');
        this.mobileDeviceName = String(message.deviceName ?? '');
        this.closeStaleConnectionsForSameDevice();
        this.restoreActiveBatchForDevice(this.mobileDeviceId);
        TransferLogger.info('RECV', '手机握手', {
          clientId: this.clientId,
          deviceId: message.deviceId,
          deviceName: message.deviceName,
          totalClients: this.server.handlers.size,
          transferringClients: this.server.countTransferringClients(),
        });
        this.server.options.onDeviceConnected({
          ...message,
          clientId: this.clientId,
          deviceId: this.mobileDeviceId || message.deviceId,
          deviceName: this.mobileDeviceName || message.deviceName || '手机',
          ip: this.clientId.split(':')[0] ?? '',
          port: TRANSFER_PORT,
          connectedClients: this.server.handlers.size,
          transferringClients: this.server.countTransferringClients(),
        });
        this.socket.write(
          encodeJson({
            type: MessageType.HANDSHAKE,
            version: 1,
            deviceId: this.server.options.deviceId,
            deviceName: this.server.options.deviceName,
            platform: this.server.options.platform,
            transferMode: this.server.options.getTransferMode(),
            capabilities: ['wifi', 'usb', 'resume', 'incremental'],
          }),
        );
        break;

      case MessageType.FILE_LIST: {
        this.clearFileReceiveTimer();
        if (this.activeTransfer) {
          this.abortActiveTransfer('new batch');
        }
        this.receivingBinary = false;
        this.completedFileIds = [];

        const files = (message.files as FileMeta[]) || [];
        this.batchId = (message.batchId as string) || null;
        this.pendingFiles = files;
        this.batchFileCount = files.length;
        this.batchCompleted = 0;
        this.batchTotalBytes = 0;
        this.archiveNotified = false;

        const skipIds = this.server.syncIndex.filterSkipIds(files);
        this.batchExpectedCount = files.length - skipIds.length;
        this.batchBytesExpected = files
          .filter((f) => !skipIds.includes(f.id))
          .reduce((sum, f) => sum + f.size, 0);
        this.batchBytesCompleted = 0;

        TransferLogger.info('RECV', '收到文件列表 FILE_LIST', {
          batchId: this.batchId,
          fileCount: files.length,
          toReceive: this.batchExpectedCount,
          skipCount: skipIds.length,
          totalBytes: this.batchBytesExpected,
        });

        const resumeOffsets: Record<string, number> = {};

        for (const f of files) {
          if (skipIds.includes(f.id)) continue;
          const saved = this.getResumeState(f.id);
          if (saved && saved.size === f.size && saved.offset > 0 && saved.offset < f.size) {
            resumeOffsets[f.id] = saved.offset;
          }
        }

        this.socket.write(
          encodeJson({
            type: MessageType.FILE_LIST_ACK,
            skipIds,
            resumeOffsets,
            batchId: this.batchId,
          }),
        );

        if (this.batchExpectedCount > 0) {
          this.server.options.onTransferStart?.({
            filesTotal: this.batchExpectedCount,
            totalBytes: this.batchBytesExpected,
          });
        }

        // 全部为增量跳过：直接通知完成
        if (this.batchExpectedCount === 0 && files.length > 0) {
          TransferLogger.info('RECV', '全部增量跳过，直接完成批次', { batchId: this.batchId });
          this.socket.write(
            encodeJson({
              type: MessageType.TRANSFER_COMPLETE,
              fileCount: 0,
              totalBytes: 0,
              batchId: this.batchId,
            }),
          );
          this.server.options.onTransferComplete({ fileCount: 0, totalBytes: 0 });
          if (this.mobileDeviceId) {
            this.server.clearActiveBatchForDevice(this.mobileDeviceId);
          }
        }

        this.persistActiveBatch();
        break;
      }

      case MessageType.FILE_START: {
        if (this.mobileDeviceId) {
          this.restoreActiveBatchForDevice(this.mobileDeviceId);
        }
        if (this.diskFlushInProgress) {
          TransferLogger.warn('RECV', '上一文件仍在落盘，暂拒 FILE_START');
          this.sendError('上一文件仍在写入磁盘，请等待完成后再传下一文件', message.fileId as string);
          break;
        }
        if (this.activeTransfer) {
          TransferLogger.warn('RECV', '仍有进行中的接收，暂拒 FILE_START');
          this.sendError('上一文件仍在接收中', message.fileId as string);
          break;
        }

        const file = message.file as FileMeta;
        let resumeFrom = (message.resumeFrom as number) || 0;

        TransferLogger.info('RECV', '收到 FILE_START', {
          fileId: file.id,
          fileName: file.name,
          size: file.size,
          resumeFrom,
        });

        const saved = this.getResumeState(file.id);
        if (saved && saved.size === file.size && saved.offset > resumeFrom) {
          resumeFrom = saved.offset;
        }

        this.startFileReceive(file, resumeFrom);
        break;
      }

      case MessageType.RESUME_REQUEST: {
        if (this.mobileDeviceId) {
          this.restoreActiveBatchForDevice(this.mobileDeviceId);
        }
        const fileId = message.fileId as string;
        const requestedOffset = (message.offset as number) || 0;
        const saved = this.getResumeState(fileId);

        if (saved?.savePath && existsSync(saved.savePath)) {
          const stat = statSync(saved.savePath);
          const completeOnDisk =
            saved.size > 0 && stat.size >= saved.size && requestedOffset >= saved.size;

          if (completeOnDisk || this.completedFileIds.includes(fileId)) {
            TransferLogger.info('RECV', '文件已落盘，补发 FILE_COMPLETE', {
              clientId: this.clientId,
              fileId,
              size: stat.size,
            });
            this.resendFileComplete(
              fileId,
              basename(saved.savePath),
              saved.savePath,
              saved.size,
              saved.hash,
            );
            break;
          }
        }

        const partPath = saved?.savePath ? this.partPathFor(saved.savePath) : null;
        if (partPath && existsSync(partPath)) {
          const stat = statSync(partPath);
          if (saved && saved.size > 0 && stat.size >= saved.size) {
            this.promotePartToFinal(partPath, saved.savePath);
            this.resendFileComplete(
              fileId,
              basename(saved.savePath),
              saved.savePath,
              saved.size,
              saved.hash,
            );
            break;
          }
        }

        if (saved) {
          this.socket.write(
            encodeJson({
              type: MessageType.FILE_LIST_ACK,
              skipIds: [],
              resumeOffsets: { [fileId]: saved.offset },
            }),
          );
        }
        break;
      }

      case MessageType.TRANSFER_CANCEL:
        this.handleTransferCancel(String(message.reason ?? 'user_cancelled'));
        break;

      case MessageType.PING:
        this.socket.write(encodeJson({ type: MessageType.PONG, timestamp: Date.now() }));
        break;
    }
  }

  private startFileReceive(file: FileMeta, resumeFrom: number): void {
    if (this.activeTransfer && this.activeTransfer.fileId !== file.id) {
      this.abortActiveTransfer('收到新文件，已重置上一文件接收状态');
    }

    this.currentFileName = file.name;
    const existing = this.getResumeState(file.id);
    let savePath: string;

    if (existing && existing.savePath && existsSync(existing.savePath)) {
      savePath = existing.savePath;
    } else {
      savePath = this.server.options.archiveService.getArchivePathForFile(file);
    }

    const partPath = this.partPathFor(savePath);
    const legacyPartial = this.migrateLegacyPartialToPart(savePath, file.size);
    if (legacyPartial > resumeFrom) {
      resumeFrom = legacyPartial;
    }
    if (existsSync(partPath)) {
      const partStat = statSync(partPath);
      if (partStat.size > resumeFrom && partStat.size < file.size) {
        resumeFrom = partStat.size;
      }
    }

    const dir = dirname(savePath);
    if (!existsSync(dir)) mkdirSync(dir, { recursive: true });

    if (!this.archiveNotified) {
      this.archiveNotified = true;
      const archivePath = this.server.options.archiveService.getArchivePath();
      this.socket.write(
        encodeJson({
          type: MessageType.ARCHIVE_NOTIFY,
          archivePath,
          fileCount: 0,
        }),
      );
    }

    if (file.size === 0) {
      const fd = openSync(savePath, 'w');
      closeSync(fd);
      this.finalizeWrittenFile(file.id, file.name, file.hash, 0, savePath);
      this.processBuffer();
      return;
    }

    const pipe = createFileReceivePipe({
      fileId: file.id,
      savePath: partPath,
      resumeFrom,
      onChunk: (progress) => {
        this.handleReceivedChunk(file.id, file.hash, file.size, savePath, progress);
      },
    });

    pipe.writeStream.on('finish', () => {
      this.onFilePipeFinished(file.id, file.name, file.hash, file.size, savePath);
    });

    pipe.writeStream.on('error', (err) => {
      TransferLogger.error('RECV', '写盘流错误', { fileId: file.id, error: err.message });
      this.sendError(`写入文件失败: ${err.message}`, file.id, this.activeTransfer?.transferredBytes);
      this.abortActiveTransfer(err.message);
    });

    pipe.parser.on('error', (err) => {
      TransferLogger.error('RECV', '块解析流错误', { fileId: file.id, error: err.message });
      this.sendError(`接收文件块失败: ${err.message}`, file.id, this.activeTransfer?.transferredBytes);
      this.abortActiveTransfer(err.message);
    });

    this.activeTransfer = {
      fileId: file.id,
      fileName: file.name,
      fileHash: file.hash,
      totalSize: file.size,
      transferredBytes: resumeFrom,
      savePath,
      partPath,
      pipe,
    };

    this.setResumeState(file.id, {
      offset: resumeFrom,
      savePath,
      hash: file.hash,
      size: file.size,
    });

    this.receivingBinary = true;
    this.chunksReceived = 0;
    this.lastChunkLogAt = 0;
    this.resetFileReceiveTimer();
    TransferLogger.info('RECV', '开始 pipe 接收（Socket→解析→写盘）', {
      fileId: file.id,
      savePath,
      partPath,
      resumeFrom,
      totalSize: file.size,
    });
    this.feedParserFromBuffer();
  }

  private handleReceivedChunk(
    fileId: string,
    fileHash: string | undefined,
    totalSize: number,
    savePath: string,
    progress: FileChunkProgress,
  ): void {
    const active = this.activeTransfer;
    if (!active || active.fileId !== fileId) return;

    active.transferredBytes = progress.receivedBytes;
    this.chunksReceived++;
    this.resetFileReceiveTimer();

    const now = Date.now();
    if (now - this.lastChunkLogAt >= 2000 || progress.isLast) {
      this.lastChunkLogAt = now;
      TransferLogger.info('RECV', progress.isLast ? '收到最后一块' : '接收进度', {
        fileId,
        offset: progress.header.offset,
        chunkLen: progress.header.length,
        received: progress.receivedBytes,
        total: totalSize,
        progress: totalSize > 0 ? progress.receivedBytes / totalSize : 0,
        isLast: progress.isLast,
        chunksReceived: this.chunksReceived,
      });
    }

    this.setResumeState(fileId, {
      offset: progress.receivedBytes,
      savePath,
      hash: fileHash,
      size: totalSize,
    });

    const fileProgress: TransferProgressMessage = {
      type: MessageType.TRANSFER_PROGRESS,
      fileId,
      transferredBytes: progress.receivedBytes,
      totalBytes: totalSize,
      speed: 0,
      eta: 0,
      progress: totalSize > 0 ? progress.receivedBytes / totalSize : 0,
    };
    this.emitProgress(this.buildBatchProgress(fileProgress));
  }

  private onFilePipeFinished(
    fileId: string,
    fileName: string,
    fileHash: string | undefined,
    totalSize: number,
    savePath: string,
  ): void {
    const active = this.activeTransfer;
    if (!active || active.fileId !== fileId) return;

    const receivedBytes = active.transferredBytes;
    this.activeTransfer = null;
    this.receivingBinary = false;
    this.clearFileReceiveTimer();
    this.finalizeWrittenFile(fileId, fileName, fileHash, totalSize, savePath, receivedBytes);
  }

  /** writeStream finish 后 fsync 并发送 FILE_COMPLETE */
  private finalizeWrittenFile(
    fileId: string,
    fileName: string,
    fileHash: string | undefined,
    totalSize: number,
    savePath: string,
    receivedBytes?: number,
  ): void {
    this.diskFlushInProgress = true;

    try {
      if (totalSize > 0 && receivedBytes != null && receivedBytes !== totalSize) {
        TransferLogger.error('RECV', '接收字节不完整', {
          fileId,
          receivedBytes,
          totalSize,
        });
        this.sendError(`接收字节不完整 (${receivedBytes}/${totalSize})`, fileId, receivedBytes);
        this.diskFlushInProgress = false;
        return;
      }

      if (!existsSync(savePath)) {
        const partPath = this.partPathFor(savePath);
        if (!existsSync(partPath)) {
          this.sendError('文件保存路径不存在', fileId);
          this.diskFlushInProgress = false;
          return;
        }
        this.promotePartToFinal(partPath, savePath);
      }

      if (!existsSync(savePath)) {
        this.sendError('文件保存路径不存在', fileId);
        this.diskFlushInProgress = false;
        return;
      }

      const fd = openSync(savePath, 'r+');
      fsyncSync(fd);
      closeSync(fd);

      const stat = statSync(savePath);
      if (stat.size !== totalSize) {
        TransferLogger.error('RECV', '落盘大小校验失败', {
          fileId,
          expected: totalSize,
          actual: stat.size,
        });
        this.sendError(`落盘大小不一致 (${stat.size}/${totalSize})`, fileId, stat.size);
        this.diskFlushInProgress = false;
        return;
      }

      TransferLogger.info('RECV', 'pipe 落盘完成，发送 FILE_COMPLETE', {
        fileId,
        fileName,
        size: stat.size,
        savePath,
      });
      this.diskFlushInProgress = false;
      this.finishFile(fileId, fileName, fileHash, totalSize, savePath);
      this.processBuffer();
    } catch (err) {
      const msg = err instanceof Error ? err.message : String(err);
      this.diskFlushInProgress = false;
      TransferLogger.error('RECV', '落盘校验异常', { fileId, error: msg });
      this.sendError(`落盘校验失败: ${msg}`, fileId, receivedBytes);
    }
  }

  private resetFileReceiveTimer(): void {
    if (this.fileReceiveTimer) clearTimeout(this.fileReceiveTimer);
    const timeoutMs = this.getFileReceiveTimeoutMs();
    this.fileReceiveTimer = setTimeout(() => {
      const active = this.activeTransfer;
      TransferLogger.error('RECV', `文件接收超时（${Math.round(timeoutMs / 1000)}s 无新数据块）`, {
        fileId: active?.fileId,
        fileName: active?.fileName,
        receivedBytes: active?.transferredBytes,
        expectedBytes: active?.totalSize,
        progress:
          active && active.totalSize > 0
            ? active.transferredBytes / active.totalSize
            : 0,
        bufferBytes: this.buffer.length,
        receivingBinary: this.receivingBinary,
        chunksReceived: this.chunksReceived,
      });
      const fileId = active?.fileId;
      const resumeOffset = active?.transferredBytes ?? 0;
      if (active && resumeOffset > 0) {
        this.setResumeState(active.fileId, {
          offset: resumeOffset,
          savePath: active.savePath,
          hash: active.fileHash,
          size: active.totalSize,
        });
      }
      this.sendError('文件接收超时，请检查网络或数据线连接', fileId, resumeOffset);
      this.abortActiveTransfer('文件接收超时');
    }, timeoutMs);
  }

  private getFileReceiveTimeoutMs(): number {
    const active = this.activeTransfer;
    if (!active || active.totalSize <= 0) {
      return ClientHandler.FILE_RECEIVE_TIMEOUT_MIN_MS;
    }

    const remaining = Math.max(0, active.totalSize - active.transferredBytes);
    if (remaining <= 0) return ClientHandler.FILE_RECEIVE_TIMEOUT_MIN_MS;

    const minSpeedBytesPerSec = 48 * 1024;
    const estimatedMs = (remaining / minSpeedBytesPerSec) * 1000 + 90_000;
    return Math.min(
      Math.max(ClientHandler.FILE_RECEIVE_TIMEOUT_MIN_MS, estimatedMs),
      ClientHandler.FILE_RECEIVE_TIMEOUT_MAX_MS,
    );
  }

  private clearFileReceiveTimer(): void {
    if (this.fileReceiveTimer) {
      clearTimeout(this.fileReceiveTimer);
      this.fileReceiveTimer = null;
    }
  }

  private sendError(message: string, fileId?: string, resumeOffset?: number): void {
    try {
      if (this.socket.destroyed) return;
      this.socket.write(
        encodeJson({
          type: MessageType.ERROR,
          message,
          fileId,
          resumeOffset,
        }),
      );
    } catch {
      // socket closed
    }
  }

  private closeTransferPipe(transfer?: ActiveTransfer | null): void {
    transfer?.pipe.abort();
  }

  private abortActiveTransfer(reason: string): void {
    TransferLogger.warn('RECV', '中止文件接收', {
      reason,
      fileId: this.activeTransfer?.fileId,
      receivedBytes: this.activeTransfer?.transferredBytes,
    });
    this.clearFileReceiveTimer();
    this.closeTransferPipe(this.activeTransfer);
    this.activeTransfer = null;
    this.receivingBinary = false;
  }

  private hasActiveTransferSession(): boolean {
    return (
      this.activeTransfer != null ||
      this.receivingBinary ||
      this.diskFlushInProgress ||
      (this.batchExpectedCount > 0 && this.batchCompleted < this.batchExpectedCount)
    );
  }

  private resetBatchState(): void {
    this.batchId = null;
    this.pendingFiles = [];
    this.batchFileCount = 0;
    this.batchExpectedCount = 0;
    this.batchTotalBytes = 0;
    this.batchCompleted = 0;
    this.batchBytesExpected = 0;
    this.batchBytesCompleted = 0;
    this.currentFileName = '';
    this.completedFileIds = [];
    this.archiveNotified = false;
    this.pendingProgress = null;
    if (this.progressFlushTimer) {
      clearTimeout(this.progressFlushTimer);
      this.progressFlushTimer = null;
    }
  }

  private handleTransferCancel(reason: string): void {
    TransferLogger.info('RECV', '收到传输取消 TRANSFER_CANCEL', {
      clientId: this.clientId,
      reason,
      deviceId: this.mobileDeviceId,
      fileId: this.activeTransfer?.fileId,
    });
    this.notifyTransferCancelled(reason);
  }

  private notifyTransferCancelled(reason: string, force = false): void {
    if (this.transferCancelNotified) return;
    if (!force && !this.hasActiveTransferSession()) return;

    this.transferCancelNotified = true;

    const activeTransfer = this.activeTransfer;
    const pendingFiles = [...this.pendingFiles];
    const completedFileIds = new Set(this.completedFileIds);

    this.abortActiveTransfer(`传输已取消: ${reason}`);

    if (reason === 'user_cancelled') {
      this.cleanupCancelledTransferFiles(activeTransfer, pendingFiles, completedFileIds);
    }

    this.resetBatchState();

    if (this.mobileDeviceId) {
      this.server.clearActiveBatchForDevice(this.mobileDeviceId);
    }

    this.server.options.onTransferCancelled?.({
      reason,
      deviceId: this.mobileDeviceId ?? undefined,
      deviceName: this.mobileDeviceName ?? undefined,
    });
  }

  private cleanupCancelledTransferFiles(
    activeTransfer: ActiveTransfer | null,
    pendingFiles: FileMeta[],
    completedFileIds: Set<string>,
  ): void {
    const pathsToDelete = new Set<string>();
    const fileIds = new Set<string>();

    if (activeTransfer) {
      fileIds.add(activeTransfer.fileId);
    }
    for (const file of pendingFiles) {
      fileIds.add(file.id);
    }

    for (const fileId of fileIds) {
      if (completedFileIds.has(fileId)) continue;

      const saved = this.getResumeState(fileId);
      if (saved?.savePath) {
        pathsToDelete.add(this.partPathFor(saved.savePath));
        if (existsSync(saved.savePath)) {
          const stat = statSync(saved.savePath);
          if (saved.size > 0 && stat.size < saved.size) {
            pathsToDelete.add(saved.savePath);
          }
        }
      } else if (activeTransfer?.fileId === fileId) {
        pathsToDelete.add(activeTransfer.partPath);
      }

      this.deleteResumeState(fileId);
    }

    for (const path of pathsToDelete) {
      try {
        if (existsSync(path)) {
          unlinkSync(path);
          TransferLogger.info('RECV', '已删除取消传输的临时文件', { path });
        }
      } catch (err) {
        const msg = err instanceof Error ? err.message : String(err);
        TransferLogger.warn('RECV', '删除临时文件失败', { path, error: msg });
      }
    }

    this.server.flushResumeState();
  }

  private buildBatchProgress(
    fileProgress: TransferProgressMessage,
    useBatchBytesOnly = false,
  ): TransferProgressMessage & BatchProgressMeta {
    const batchTotal =
      this.batchBytesExpected > 0 ? this.batchBytesExpected : fileProgress.totalBytes;
    const rawTransferred = useBatchBytesOnly
      ? this.batchBytesCompleted
      : this.batchBytesCompleted + fileProgress.transferredBytes;
    const batchTransferred =
      batchTotal > 0
        ? Math.min(Math.max(0, rawTransferred), batchTotal)
        : Math.max(0, rawTransferred);

    return {
      ...fileProgress,
      transferredBytes: batchTransferred,
      totalBytes: batchTotal,
      progress: batchTotal > 0 ? batchTransferred / batchTotal : fileProgress.progress,
      filesCompleted: this.batchCompleted,
      filesTotal: this.batchExpectedCount,
      currentFileName: this.currentFileName,
    };
  }

  private pushProgressToMobile(progress: TransferProgressMessage & BatchProgressMeta): void {
    // 二进制接收期间不回传进度，避免占满手机端 TCP 接收窗口导致发送侧死锁
    if (this.receivingBinary) return;

    try {
      if (this.socket.destroyed) return;
      const payload = encodeJson({
        type: MessageType.TRANSFER_PROGRESS,
        fileId: progress.fileId,
        transferredBytes: progress.transferredBytes,
        totalBytes: progress.totalBytes,
        speed: progress.speed ?? 0,
        eta: progress.eta ?? 0,
        progress: progress.progress,
        filesCompleted: progress.filesCompleted,
        filesTotal: progress.filesTotal,
        currentFileName: progress.currentFileName,
      });
      // 非阻塞：避免 progress 回写塞满 socket 导致无法继续读文件块
      this.socket.write(payload);
    } catch {
      // socket closed
    }
  }

  private deliverProgress(progress: TransferProgressMessage & BatchProgressMeta): void {
    this.server.options.onProgress(progress);
    this.pushProgressToMobile(progress);
  }

  private emitProgress(progress: TransferProgressMessage & BatchProgressMeta, force = false): void {
    if (force) {
      if (this.progressFlushTimer) {
        clearTimeout(this.progressFlushTimer);
        this.progressFlushTimer = null;
      }
      this.pendingProgress = null;
      this.lastProgressSentAt = Date.now();
      this.deliverProgress(progress);
      return;
    }

    const now = Date.now();
    if (now - this.lastProgressSentAt >= 120) {
      this.lastProgressSentAt = now;
      this.deliverProgress(progress);
      return;
    }

    this.pendingProgress = progress;
    if (this.progressFlushTimer) return;

    this.progressFlushTimer = setTimeout(() => {
      this.progressFlushTimer = null;
      if (this.pendingProgress) {
        this.lastProgressSentAt = Date.now();
        this.deliverProgress(this.pendingProgress);
        this.pendingProgress = null;
      }
    }, 120);
  }

  private finishFile(
    fileId: string,
    fileName: string,
    fileHash: string | undefined,
    totalSize: number,
    savePath: string,
  ): void {
    if (this.completedFileIds.includes(fileId)) {
      this.resendFileComplete(fileId, fileName, savePath, totalSize, fileHash);
      return;
    }

    TransferLogger.info('RECV', '已向手机发送 FILE_COMPLETE', {
      fileId,
      filesCompleted: this.batchCompleted + 1,
      filesTotal: this.batchExpectedCount,
    });

    this.deleteResumeState(fileId);

    if (fileHash) {
      this.server.syncIndex.addEntry(fileHash, savePath, totalSize);
    }

    this.batchCompleted++;
    this.batchBytesCompleted += totalSize;
    this.batchTotalBytes += totalSize;
    if (!this.completedFileIds.includes(fileId)) {
      this.completedFileIds.push(fileId);
    }
    this.persistActiveBatch();

    this.emitProgress(
      this.buildBatchProgress(
        {
          type: MessageType.TRANSFER_PROGRESS,
          fileId,
          transferredBytes: 0,
          totalBytes: totalSize,
          speed: 0,
          eta: 0,
          progress: 0,
        },
        true,
      ),
      true,
    );

    this.server.options.onFileComplete({
      id: fileId,
      name: fileName,
      path: savePath,
      size: totalSize,
      mimeType: '',
      savedPath: savePath,
      filesCompleted: this.batchCompleted,
      filesTotal: this.batchExpectedCount,
    } as FileMeta & {
      savedPath: string;
      filesCompleted: number;
      filesTotal: number;
    });

    this.socket.write(
      encodeJson({
        type: MessageType.FILE_COMPLETE,
        fileId: String(fileId),
        fileName,
        savedPath: savePath,
        filesCompleted: this.batchCompleted,
        filesTotal: this.batchExpectedCount,
        fileSize: totalSize,
      }),
    );

    if (this.batchExpectedCount > 0 && this.batchCompleted >= this.batchExpectedCount) {
      TransferLogger.info('RECV', '批次传输完成 TRANSFER_COMPLETE', {
        fileCount: this.batchCompleted,
        totalBytes: this.batchTotalBytes,
        batchId: this.batchId,
      });
      this.server.syncIndex.flush();
      this.server.flushResumeState();
      const archivePath = this.server.options.archiveService.getArchivePath();
      this.socket.write(
        encodeJson({
          type: MessageType.ARCHIVE_NOTIFY,
          archivePath,
          fileCount: this.batchCompleted,
        }),
      );
      this.socket.write(
        encodeJson({
          type: MessageType.TRANSFER_COMPLETE,
          fileCount: this.batchCompleted,
          totalBytes: this.batchTotalBytes,
          batchId: this.batchId,
        }),
      );
      this.server.options.onTransferComplete({
        fileCount: this.batchCompleted,
        totalBytes: this.batchTotalBytes,
      });
      if (this.mobileDeviceId) {
        this.server.clearActiveBatchForDevice(this.mobileDeviceId);
      }
      this.batchCompleted = 0;
      this.batchFileCount = 0;
      this.batchTotalBytes = 0;
      this.pendingFiles = [];
    }
  }

  private persistActiveBatch(): void {
    if (!this.mobileDeviceId) return;
    this.server.setActiveBatchForDevice(this.mobileDeviceId, {
      batchId: this.batchId,
      batchExpectedCount: this.batchExpectedCount,
      batchCompleted: this.batchCompleted,
      batchBytesExpected: this.batchBytesExpected,
      batchBytesCompleted: this.batchBytesCompleted,
      batchTotalBytes: this.batchTotalBytes,
      completedFileIds: [...this.completedFileIds],
      pendingFiles: this.pendingFiles,
    });
  }

  private restoreActiveBatchForDevice(deviceId: string): void {
    const batch = this.server.getActiveBatchForDevice(deviceId);
    if (batch.batchExpectedCount <= 0) return;
    if (batch.batchCompleted >= batch.batchExpectedCount) return;
    if (this.batchExpectedCount > 0) return;

    this.batchId = batch.batchId;
    this.batchExpectedCount = batch.batchExpectedCount;
    this.batchCompleted = batch.batchCompleted;
    this.batchBytesExpected = batch.batchBytesExpected;
    this.batchBytesCompleted = batch.batchBytesCompleted;
    this.batchTotalBytes = batch.batchTotalBytes;
    this.completedFileIds = [...batch.completedFileIds];
    this.pendingFiles = batch.pendingFiles;

    TransferLogger.info('RECV', '恢复批次上下文（重连）', {
      clientId: this.clientId,
      deviceId,
      batchId: this.batchId,
      batchCompleted: this.batchCompleted,
      batchExpectedCount: this.batchExpectedCount,
    });
  }

  private resendFileComplete(
    fileId: string,
    fileName: string,
    savePath: string,
    totalSize: number,
    fileHash?: string,
  ): void {
    const filesCompleted = this.batchCompleted;

    this.socket.write(
      encodeJson({
        type: MessageType.FILE_COMPLETE,
        fileId: String(fileId),
        fileName,
        savedPath: savePath,
        filesCompleted,
        filesTotal: this.batchExpectedCount,
        fileSize: totalSize,
      }),
    );

    TransferLogger.info('RECV', '补发 FILE_COMPLETE', {
      clientId: this.clientId,
      fileId,
      filesCompleted,
    });
  }

  onClose(): void {
    const wasActiveTransfer = this.hasActiveTransferSession();
    const incomplete = this.activeTransfer != null || this.diskFlushInProgress;
    const payload = {
      clientId: this.clientId,
      fileId: this.activeTransfer?.fileId,
      receivedBytes: this.activeTransfer?.transferredBytes,
      diskFlushInProgress: this.diskFlushInProgress,
    };

    if (incomplete) {
      TransferLogger.error('RECV', '传输连接异常关闭', payload);
    } else if (this.sawTransferTraffic) {
      TransferLogger.warn('RECV', '客户端连接关闭', payload);
    } else {
      TransferLogger.info('RECV', '探活连接关闭（无传输数据）', payload);
    }
    this.clearFileReceiveTimer();
    if (this.progressFlushTimer) {
      clearTimeout(this.progressFlushTimer);
      this.progressFlushTimer = null;
    }
    this.closeTransferPipe(this.activeTransfer);
    this.activeTransfer = null;

    if (!this.transferCancelNotified && wasActiveTransfer) {
      this.notifyTransferCancelled('connection_closed', true);
    } else if (
      !this.transferCancelNotified &&
      this.mobileDeviceId &&
      this.batchExpectedCount > 0 &&
      this.batchCompleted < this.batchExpectedCount
    ) {
      this.persistActiveBatch();
    }

    if (this.mobileDeviceId) {
      const remainingClients = Math.max(0, this.server.handlers.size - 1);
      this.server.options.onDeviceDisconnected?.({
        deviceId: this.mobileDeviceId,
        deviceName: this.mobileDeviceName ?? undefined,
        connectedClients: remainingClients,
      });
    }
  }
}

export class TransferServer {
  server: Server | null = null;
  options: TransferServerOptions;
  syncIndex: SyncIndexService;
  resumeState: ResumeState = {};
  private activeBatchesByDevice = new Map<string, ActiveBatchSnapshot>();
  private resumeStatePath = '';
  handlers = new Map<string, ClientHandler>();
  private stopped = false;
  private resumeSaveTimer: ReturnType<typeof setTimeout> | null = null;

  constructor(options: TransferServerOptions) {
    this.options = options;
    this.syncIndex = options.syncIndex;
    this.updateResumePath(options.archiveService.getArchivePath());
  }

  updateResumePath(archivePath: string): void {
    this.resumeStatePath = join(archivePath, '.photomate_resume.json');
    this.loadResumeState();
  }

  getActiveBatchForDevice(deviceId: string): ActiveBatchSnapshot {
    return this.activeBatchesByDevice.get(deviceId) ?? emptyActiveBatch();
  }

  setActiveBatchForDevice(deviceId: string, batch: ActiveBatchSnapshot): void {
    this.activeBatchesByDevice.set(deviceId, batch);
  }

  clearActiveBatchForDevice(deviceId: string): void {
    this.activeBatchesByDevice.delete(deviceId);
  }

  countTransferringClients(): number {
    let count = 0;
    for (const handler of this.handlers.values()) {
      if (handler.isBusy()) count++;
    }
    return count;
  }

  async start(): Promise<void> {
    this.stopped = false;
    this.server = createServer((socket) => {
      const clientId = `${socket.remoteAddress}:${socket.remotePort}`;
      const handler = new ClientHandler(socket, this, clientId);
      this.handlers.set(clientId, handler);
      try {
        socket.setNoDelay(true);
        socket.setKeepAlive(true, 30_000);
      } catch {
        socket.setNoDelay(true);
      }
      TransferLogger.info('RECV', '新客户端连接', {
        clientId,
        totalClients: this.handlers.size,
        transferringClients: this.countTransferringClients(),
      });

      socket.on('data', (data) => handler.onData(data));
      socket.on('close', () => {
        handler.onClose();
        this.handlers.delete(clientId);
      });
      socket.on('error', () => {
        handler.onClose();
        this.handlers.delete(clientId);
      });
    });

    await new Promise<void>((resolve, reject) => {
      this.server!.listen(TRANSFER_PORT, '0.0.0.0', () => resolve());
      this.server!.on('error', reject);
    });
  }

  loadResumeState(): void {
    try {
      if (existsSync(this.resumeStatePath)) {
        this.resumeState = JSON.parse(readFileSync(this.resumeStatePath, 'utf8'));
      }
    } catch {
      this.resumeState = {};
    }
  }

  saveResumeState(): void {
    try {
      const dir = dirname(this.resumeStatePath);
      if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
      writeFileSync(this.resumeStatePath, JSON.stringify(this.resumeState, null, 2));
    } catch {
      // 静默失败
    }
  }

  scheduleSaveResumeState(): void {
    if (this.resumeSaveTimer) return;
    this.resumeSaveTimer = setTimeout(() => {
      this.resumeSaveTimer = null;
      this.saveResumeState();
    }, 1000);
  }

  flushResumeState(): void {
    if (this.resumeSaveTimer) {
      clearTimeout(this.resumeSaveTimer);
      this.resumeSaveTimer = null;
    }
    this.saveResumeState();
  }

  getState() {
    return {
      connectedClients: this.handlers.size,
      resumeFiles: Object.keys(this.resumeState).length,
      indexedFiles: this.syncIndex.getCount(),
    };
  }

  stop(): void {
    if (this.stopped) return;
    this.stopped = true;

    for (const handler of this.handlers.values()) {
      handler.onClose();
    }
    this.handlers.clear();

    const server = this.server;
    this.server = null;
    server?.close();
  }
}
