import { existsSync } from 'fs';
import { join } from 'path';
import { execFile } from 'child_process';
import { promisify } from 'util';

const execFileAsync = promisify(execFile);

export interface AdbDiagnostics {
  adbPath: string | null;
  adbAvailable: boolean;
  devices: string[];
  unauthorized: string[];
  offline: string[];
  reverseActive: boolean;
  message: string;
  hint: string;
}

function adbCandidates(): string[] {
  const list: string[] = [];
  if (process.env.ADB) list.push(process.env.ADB);
  if (process.env.ANDROID_HOME) {
    list.push(join(process.env.ANDROID_HOME, 'platform-tools', 'adb.exe'));
    list.push(join(process.env.ANDROID_HOME, 'platform-tools', 'adb'));
  }
  if (process.env.ANDROID_SDK_ROOT) {
    list.push(join(process.env.ANDROID_SDK_ROOT, 'platform-tools', 'adb.exe'));
    list.push(join(process.env.ANDROID_SDK_ROOT, 'platform-tools', 'adb'));
  }
  const localAppData = process.env.LOCALAPPDATA;
  if (localAppData) {
    list.push(join(localAppData, 'Android', 'Sdk', 'platform-tools', 'adb.exe'));
  }
  const userProfile = process.env.USERPROFILE;
  if (userProfile) {
    list.push(join(userProfile, 'AppData', 'Local', 'Android', 'Sdk', 'platform-tools', 'adb.exe'));
  }
  list.push('D:\\android\\android-sdk-windows\\platform-tools\\adb.exe');
  list.push('adb');
  return list;
}

export function resolveAdbPath(): string | null {
  for (const candidate of adbCandidates()) {
    if (candidate === 'adb') return candidate;
    if (existsSync(candidate)) return candidate;
  }
  return null;
}

export async function runAdb(args: string[]): Promise<{ stdout: string; stderr: string }> {
  const adbPath = resolveAdbPath();
  if (!adbPath) {
    throw new Error('ADB_NOT_FOUND');
  }
  const { stdout, stderr } = await execFileAsync(adbPath, args, {
    windowsHide: true,
    timeout: 15000,
  });
  return { stdout: stdout.toString(), stderr: stderr.toString() };
}

export async function getAdbDiagnostics(transferPort: number): Promise<AdbDiagnostics> {
  const adbPath = resolveAdbPath();
  if (!adbPath) {
    return {
      adbPath: null,
      adbAvailable: false,
      devices: [],
      unauthorized: [],
      offline: [],
      reverseActive: false,
      message: '未找到 adb 工具',
      hint:
        '请安装 Android SDK Platform-Tools，并将 adb 加入 PATH，或设置 ANDROID_HOME 环境变量后重启影伴。',
    };
  }

  try {
    await runAdb(['start-server']);
    const { stdout } = await runAdb(['devices']);
    const lines = stdout.split('\n').slice(1).filter((l) => l.trim().length > 0);
    const devices: string[] = [];
    const unauthorized: string[] = [];
    const offline: string[] = [];

    for (const line of lines) {
      const [id, state] = line.split('\t');
      if (!id) continue;
      if (state === 'device') devices.push(id);
      else if (state === 'unauthorized') unauthorized.push(id);
      else if (state) offline.push(`${id}(${state})`);
    }

    let reverseActive = false;
    if (devices.length > 0) {
      const ports = [transferPort, 52892];
      try {
        for (const port of ports) {
          try {
            await runAdb(['reverse', '--remove', `tcp:${port}`]);
          } catch {
            // ignore
          }
          await runAdb(['reverse', `tcp:${port}`, `tcp:${port}`]);
        }
        const reverse = await runAdb(['reverse', '--list']);
        reverseActive =
          reverse.stdout.includes(`tcp:${transferPort}`) &&
          reverse.stdout.includes('tcp:52892');
      } catch {
        reverseActive = false;
      }
    }

    let message = '';
    let hint = '';

    if (devices.length > 0) {
      message = reverseActive
        ? `已检测到 ${devices.length} 台 Android 设备，adb reverse 已就绪`
        : `已检测到 ${devices.length} 台 Android 设备，正在配置 adb reverse…`;
      hint = '手机端请开启 USB 调试并保持数据线连接。';
    } else if (unauthorized.length > 0) {
      message = '手机已连接但未授权 USB 调试';
      hint = '请在手机上点击「允许 USB 调试」，然后重新插拔数据线。';
    } else if (offline.length > 0) {
      message = '检测到设备但状态异常';
      hint = '请将手机 USB 模式改为「文件传输 / MTP」，重新插拔数据线后再试。';
    } else {
      message = 'adb 正常，但未检测到 Android 设备';
      hint =
        '1. 手机开启「开发者选项 → USB 调试」\n2. USB 连接模式选「文件传输」\n3. 换数据线 / USB 口后重试\n4. 仍无效请安装手机厂商 USB 驱动';
    }

    return {
      adbPath,
      adbAvailable: true,
      devices,
      unauthorized,
      offline,
      reverseActive,
      message,
      hint,
    };
  } catch (err) {
    const msg = err instanceof Error ? err.message : String(err);
    return {
      adbPath,
      adbAvailable: false,
      devices: [],
      unauthorized: [],
      offline: [],
      reverseActive: false,
      message: `adb 执行失败: ${msg}`,
      hint: '请确认 adb 可执行，或关闭占用 adb 的其他工具（如 Android Studio）后重试。',
    };
  }
}
