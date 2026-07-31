import { existsSync, readFileSync, writeFileSync, mkdirSync } from 'fs';
import { join } from 'path';
import { app } from 'electron';

export interface AppConfig {
  archivePath: string;
  aiToolPath?: string;
}

const CONFIG_FILE = 'photomate-config.json';

export class ConfigStore {
  private config: AppConfig;

  constructor(defaultArchivePath: string) {
    this.config = { archivePath: defaultArchivePath };
    this.load();
  }

  private getConfigPath(): string {
    return join(app.getPath('userData'), CONFIG_FILE);
  }

  private load(): void {
    try {
      const path = this.getConfigPath();
      if (existsSync(path)) {
        this.config = JSON.parse(readFileSync(path, 'utf8')) as AppConfig;
      }
    } catch {
      // 使用默认
    }
  }

  save(): void {
    try {
      const path = this.getConfigPath();
      const dir = join(app.getPath('userData'));
      if (!existsSync(dir)) mkdirSync(dir, { recursive: true });
      writeFileSync(path, JSON.stringify(this.config, null, 2));
    } catch {
      // 静默失败
    }
  }

  getArchivePath(): string {
    return this.config.archivePath;
  }

  setArchivePath(path: string): void {
    this.config.archivePath = path;
    this.save();
  }

  getAiToolPath(): string | undefined {
    return this.config.aiToolPath;
  }

  setAiToolPath(path: string): void {
    this.config.aiToolPath = path;
    this.save();
  }

  getConfig(): AppConfig {
    return { ...this.config };
  }
}
