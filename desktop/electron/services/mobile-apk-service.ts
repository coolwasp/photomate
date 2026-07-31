import { createServer, Server } from 'http';
import { createReadStream, existsSync, statSync } from 'fs';
import { join, dirname } from 'path';
import { app } from 'electron';
import QRCode from 'qrcode';
import { getLocalIp } from '../utils/device';

export const APK_DOWNLOAD_PORT = 52891;
export const APK_FILE_NAME = 'app-release.apk';

export interface MobileAppInstallInfo {
  available: boolean;
  downloadUrl: string;
  qrDataUrl: string;
  apkPath: string;
  apkDir: string;
  fileSize: number;
  fileSizeLabel: string;
  localIp: string;
  port: number;
  message: string;
}

function formatSize(bytes: number): string {
  if (bytes < 1024) return `${bytes} B`;
  if (bytes < 1024 * 1024) return `${(bytes / 1024).toFixed(1)} KB`;
  if (bytes < 1024 * 1024 * 1024) return `${(bytes / (1024 * 1024)).toFixed(1)} MB`;
  return `${(bytes / (1024 * 1024 * 1024)).toFixed(2)} GB`;
}

export class MobileApkService {
  private server: Server | null = null;
  private apkPath: string | null = null;
  private startPromise: Promise<void> | null = null;

  resolveApkPath(): string | null {
    const candidates = [
      join(dirname(process.execPath), APK_FILE_NAME),
      join(process.resourcesPath, APK_FILE_NAME),
      join(process.resourcesPath, '..', APK_FILE_NAME),
    ];

    if (!app.isPackaged) {
      candidates.push(
        join(app.getAppPath(), '..', 'mobile', 'build', 'app', 'outputs', 'flutter-apk', APK_FILE_NAME),
        join(app.getAppPath(), '..', '..', 'mobile', 'build', 'app', 'outputs', 'flutter-apk', APK_FILE_NAME),
      );
    }

    for (const candidate of candidates) {
      if (existsSync(candidate)) {
        return candidate;
      }
    }
    return null;
  }

  async ensureStarted(): Promise<void> {
    if (this.startPromise) {
      await this.startPromise;
      return;
    }

    this.startPromise = this.startInternal();
    try {
      await this.startPromise;
    } catch (err) {
      this.startPromise = null;
      throw err;
    }
  }

  private async startInternal(): Promise<void> {
    this.apkPath = this.resolveApkPath();
    if (!this.apkPath) return;
    if (this.server) return;

    await new Promise<void>((resolve, reject) => {
      const server = createServer((req, res) => {
        const path = req.url?.split('?')[0] ?? '/';
        if (path !== '/' && path !== `/${APK_FILE_NAME}`) {
          res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('Not Found');
          return;
        }

        const apk = this.apkPath;
        if (!apk || !existsSync(apk)) {
          res.writeHead(404, { 'Content-Type': 'text/plain; charset=utf-8' });
          res.end('APK 文件不存在');
          return;
        }

        res.writeHead(200, {
          'Content-Type': 'application/vnd.android.package-archive',
          'Content-Disposition': `attachment; filename="${APK_FILE_NAME}"`,
          'Content-Length': statSync(apk).size,
          'Cache-Control': 'no-store',
        });
        createReadStream(apk).pipe(res);
      });

      server.on('error', reject);
      server.listen(APK_DOWNLOAD_PORT, '0.0.0.0', () => {
        this.server = server;
        resolve();
      });
    });
  }

  stop(): void {
    if (this.server) {
      this.server.close();
      this.server = null;
    }
    this.startPromise = null;
  }

  async getInstallInfo(): Promise<MobileAppInstallInfo> {
    this.apkPath = this.resolveApkPath();
    const localIp = getLocalIp();
    const apkDir = this.apkPath ? dirname(this.apkPath) : dirname(process.execPath);

    if (!this.apkPath) {
      return {
        available: false,
        downloadUrl: '',
        qrDataUrl: '',
        apkPath: join(apkDir, APK_FILE_NAME),
        apkDir,
        fileSize: 0,
        fileSizeLabel: '—',
        localIp,
        port: APK_DOWNLOAD_PORT,
        message: `未找到安装包。请将 ${APK_FILE_NAME} 放到电脑端程序同一目录：${apkDir}`,
      };
    }

    await this.ensureStarted();

    const downloadUrl = `http://${localIp}:${APK_DOWNLOAD_PORT}/${APK_FILE_NAME}`;
    const fileSize = statSync(this.apkPath).size;
    const qrDataUrl = await QRCode.toDataURL(downloadUrl, {
      width: 280,
      margin: 2,
      color: { dark: '#3d3028', light: '#fffaf5' },
    });

    return {
      available: true,
      downloadUrl,
      qrDataUrl,
      apkPath: this.apkPath,
      apkDir,
      fileSize,
      fileSizeLabel: formatSize(fileSize),
      localIp,
      port: APK_DOWNLOAD_PORT,
      message: '请使用安卓手机扫描下方二维码下载并安装影伴 App',
    };
  }
}
