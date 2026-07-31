import { appendFileSync, existsSync, mkdirSync, readFileSync, writeFileSync } from 'fs';
import { join } from 'path';
import { app } from 'electron';

export type TransferLogLevel = 'INFO' | 'WARN' | 'ERROR';

export interface TransferLogEntry {
  time: string;
  level: TransferLogLevel;
  tag: string;
  message: string;
  data?: Record<string, unknown>;
}

const MAX_MEMORY_ENTRIES = 300;
const memoryEntries: TransferLogEntry[] = [];

function logDir(): string {
  const dir = join(app.getPath('userData'), 'logs');
  if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
  return dir;
}

function logFilePath(): string {
  return join(logDir(), 'transfer.log');
}

function formatLine(entry: TransferLogEntry): string {
  const dataStr = entry.data ? ` | ${JSON.stringify(entry.data)}` : '';
  return `[${entry.time}] [${entry.level}] [${entry.tag}] ${entry.message}${dataStr}\n`;
}

function pushEntry(entry: TransferLogEntry): void {
  memoryEntries.push(entry);
  if (memoryEntries.length > MAX_MEMORY_ENTRIES) {
    memoryEntries.splice(0, memoryEntries.length - MAX_MEMORY_ENTRIES);
  }

  try {
    appendFileSync(logFilePath(), formatLine(entry), 'utf8');
  } catch {
    // 静默
  }

  const prefix = entry.level === 'ERROR' ? '❌' : entry.level === 'WARN' ? '⚠️' : 'ℹ️';
  console.log(`${prefix} [Transfer/${entry.tag}] ${entry.message}`, entry.data ?? '');
}

export const TransferLogger = {
  info(tag: string, message: string, data?: Record<string, unknown>): void {
    pushEntry({
      time: new Date().toISOString(),
      level: 'INFO',
      tag,
      message,
      data,
    });
  },

  warn(tag: string, message: string, data?: Record<string, unknown>): void {
    pushEntry({
      time: new Date().toISOString(),
      level: 'WARN',
      tag,
      message,
      data,
    });
  },

  error(tag: string, message: string, data?: Record<string, unknown>): void {
    pushEntry({
      time: new Date().toISOString(),
      level: 'ERROR',
      tag,
      message,
      data,
    });
  },

  getLogPath(): string {
    return logFilePath();
  },

  getRecentEntries(limit = 100): TransferLogEntry[] {
    return memoryEntries.slice(-limit);
  },

  clearLogFile(): void {
    try {
      writeFileSync(logFilePath(), '', 'utf8');
    } catch {
      // 静默
    }
  },

  readTail(maxLines = 200): string {
    try {
      if (!existsSync(logFilePath())) return '';
      const content = readFileSync(logFilePath(), 'utf8');
      const lines = content.split('\n').filter((l) => l.trim().length > 0);
      return lines.slice(-maxLines).join('\n');
    } catch {
      return '';
    }
  },
};
