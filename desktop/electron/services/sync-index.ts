import { existsSync, readFileSync, writeFileSync, mkdirSync } from 'fs';
import { join, dirname } from 'path';

export interface SyncIndexEntry {
  hash: string;
  path: string;
  size: number;
  backedUpAt: number;
}

export class SyncIndexService {
  private indexPath: string;
  private entries = new Map<string, SyncIndexEntry>();

  constructor(archivePath: string) {
    this.indexPath = join(archivePath, '.photomate_index.json');
    this.load();
  }

  updateArchivePath(archivePath: string): void {
    this.indexPath = join(archivePath, '.photomate_index.json');
    this.load();
  }

  private load(): void {
    this.entries.clear();
    try {
      if (existsSync(this.indexPath)) {
        const data = JSON.parse(readFileSync(this.indexPath, 'utf8')) as SyncIndexEntry[];
        for (const entry of data) {
          this.entries.set(entry.hash, entry);
        }
      }
    } catch {
      this.entries.clear();
    }
  }

  private save(): void {
    try {
      const dir = dirname(this.indexPath);
      if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
      writeFileSync(
        this.indexPath,
        JSON.stringify(Array.from(this.entries.values()), null, 2),
      );
    } catch {
      // 静默失败
    }
  }

  /** 检查 hash 是否已备份 */
  hasHash(hash: string, size: number): boolean {
    const entry = this.entries.get(hash);
    return entry != null && entry.size === size;
  }

  /** 增量过滤：返回应跳过的 fileId 列表 */
  filterSkipIds(
    files: { id: string; hash?: string; size: number }[],
  ): string[] {
    const skip: string[] = [];
    for (const f of files) {
      if (f.hash && this.hasHash(f.hash, f.size)) {
        skip.push(f.id);
      }
    }
    return skip;
  }

  addEntry(hash: string, path: string, size: number): void {
    this.entries.set(hash, {
      hash,
      path,
      size,
      backedUpAt: Date.now(),
    });
    this.scheduleSave();
  }

  /** 批次结束时立即落盘 */
  flush(): void {
    if (this.saveTimer) {
      clearTimeout(this.saveTimer);
      this.saveTimer = null;
    }
    this.save();
  }

  private saveTimer: ReturnType<typeof setTimeout> | null = null;

  private scheduleSave(): void {
    if (this.saveTimer) return;
    this.saveTimer = setTimeout(() => {
      this.saveTimer = null;
      this.save();
    }, 800);
  }

  getCount(): number {
    return this.entries.size;
  }
}
