import { existsSync, mkdirSync, readdirSync, statSync } from 'fs';
import { join, extname } from 'path';
import type { FileMeta } from '../../../packages/protocol/typescript/protocol';

export interface ArchiveStats {
  totalFiles: number;
  totalSize: number;
  yearMonths: string[];
}

export class ArchiveService {
  private archivePath: string;

  constructor(defaultPath: string) {
    this.archivePath = defaultPath;
    if (!existsSync(this.archivePath)) {
      mkdirSync(this.archivePath, { recursive: true });
    }
  }

  getArchivePath(): string {
    return this.archivePath;
  }

  setArchivePath(path: string): void {
    this.archivePath = path;
    if (!existsSync(this.archivePath)) {
      mkdirSync(this.archivePath, { recursive: true });
    }
  }

  /**
   * 按年月自动归档: Pictures/影伴备份/2025/05/filename.jpg
   */
  getArchivePathForFile(file: FileMeta): string {
    const date = file.createdAt
      ? new Date(file.createdAt)
      : file.modifiedAt
        ? new Date(file.modifiedAt)
        : new Date();

    const year = date.getFullYear().toString();
    const month = (date.getMonth() + 1).toString().padStart(2, '0');
    const yearMonth = `${year}/${month}`;

    // 保留原始文件名，避免重复
    const safeName = this.sanitizeFileName(file.name);
    const targetDir = join(this.archivePath, yearMonth);
    let targetPath = join(targetDir, safeName);

    // 处理重名
    if (existsSync(targetPath)) {
      const ext = extname(safeName);
      const base = safeName.slice(0, -ext.length);
      let counter = 1;
      while (existsSync(targetPath)) {
        targetPath = join(targetDir, `${base}_${counter}${ext}`);
        counter++;
      }
    }

    return targetPath;
  }

  private sanitizeFileName(name: string): string {
    return name.replace(/[<>:"/\\|?*]/g, '_');
  }

  getStats(): ArchiveStats {
    const stats: ArchiveStats = {
      totalFiles: 0,
      totalSize: 0,
      yearMonths: [],
    };

    if (!existsSync(this.archivePath)) return stats;

    const yearMonths = new Set<string>();

    const walk = (dir: string) => {
      const entries = readdirSync(dir, { withFileTypes: true });
      for (const entry of entries) {
        const fullPath = join(dir, entry.name);
        if (entry.isDirectory()) {
          if (/^\d{4}$/.test(entry.name) || /^\d{2}$/.test(entry.name)) {
            const rel = fullPath.replace(this.archivePath, '').replace(/\\/g, '/');
            if (rel.match(/\/\d{4}\/\d{2}$/)) {
              yearMonths.add(rel.replace(/^\//, ''));
            }
          }
          walk(fullPath);
        } else if (entry.isFile() && !entry.name.startsWith('.')) {
          stats.totalFiles++;
          stats.totalSize += statSync(fullPath).size;
        }
      }
    };

    walk(this.archivePath);
    stats.yearMonths = Array.from(yearMonths).sort().reverse();
    return stats;
  }
}
