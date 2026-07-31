import { existsSync } from 'fs';
import { dirname, join, resolve } from 'path';

const EXE_NAME = 'PhotoSelector.exe';

function candidatesFromHome(home: string): string[] {
  const trimmed = home.trim().replace(/^["']|["']$/g, '');
  if (!trimmed) return [];

  if (/\.exe$/i.test(trimmed)) {
    return [trimmed];
  }

  return [
    join(trimmed, EXE_NAME),
    join(trimmed, 'PhotoSelector', EXE_NAME),
    join(trimmed, 'bin', EXE_NAME),
  ];
}

/** 解析 PhotoSelector 可执行文件路径 */
export function resolvePhotoSelectorExe(): string | null {
  const envHome = process.env.PHOTOSELECTOR_HOME ?? process.env.photoselector_home;
  if (envHome) {
    for (const candidate of candidatesFromHome(envHome)) {
      if (existsSync(candidate)) {
        return resolve(candidate);
      }
    }
  }

  const appDir = dirname(process.execPath);
  const parentDir = dirname(appDir);
  const defaultPath = join(parentDir, 'PhotoSelector', EXE_NAME);
  if (existsSync(defaultPath)) {
    return resolve(defaultPath);
  }

  return null;
}

export function photoSelectorNotFoundMessage(): string {
  const envHome = process.env.PHOTOSELECTOR_HOME ?? process.env.photoselector_home;
  const appDir = dirname(process.execPath);
  const parentDir = dirname(appDir);
  const defaultPath = join(parentDir, 'PhotoSelector', EXE_NAME);

  if (envHome) {
    return (
      `已设置环境变量 PHOTOSELECTOR_HOME=${envHome}，但未找到 ${EXE_NAME}。\n\n` +
      `请确认该目录下存在 PhotoSelector.exe，或将其设为 PhotoSelector 安装根目录。\n` +
      `修改环境变量后请重启影伴。`
    );
  }

  return (
    `未找到照片筛选工具 PhotoSelector.exe。\n\n` +
    `请任选一种方式：\n` +
    `1. 将 PhotoSelector 放在与影伴同级目录：\n   ${defaultPath}\n` +
    `2. 设置系统环境变量 PHOTOSELECTOR_HOME 指向 PhotoSelector 安装目录，然后重启影伴。`
  );
}

export function photoSelectorExeName(): string {
  return EXE_NAME;
}

export function photoSelectorDefaultPath(): string {
  const parentDir = dirname(dirname(process.execPath));
  return join(parentDir, 'PhotoSelector', EXE_NAME);
}
