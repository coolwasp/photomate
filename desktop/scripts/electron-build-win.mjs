import { execSync, spawnSync } from 'child_process';
import { copyFileSync, existsSync, readdirSync, rmSync } from 'fs';
import { join, dirname } from 'path';
import { fileURLToPath } from 'url';
import { setTimeout as delay } from 'node:timers/promises';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const defaultOutput = process.env.PHOTOMATE_BUILD_OUTPUT || 'release-build';

function run(cmd, args, options = {}) {
  const result = spawnSync(cmd, args, {
    cwd: root,
    stdio: 'inherit',
    shell: true,
    ...options,
  });
  if (result.status !== 0) {
    process.exit(result.status ?? 1);
  }
}

function killLockingProcesses() {
  if (process.platform !== 'win32') return;
  for (const name of ['PhotoMate.exe', 'electron.exe', '影伴 PhotoMate.exe']) {
    try {
      execSync(`taskkill /F /IM "${name}" /T`, { stdio: 'ignore' });
      console.log(`[prebuild] 已结束进程: ${name}`);
    } catch {
      // 进程不存在
    }
  }
}

function canRemoveDir(dir) {
  if (!existsSync(dir)) return true;
  try {
    rmSync(dir, { recursive: true, force: true });
    console.log(`[prebuild] 已清理: ${dir}`);
    return true;
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.warn(`[prebuild] 无法清理 ${dir}: ${message}`);
    return false;
  }
}

function resolveOutputDir() {
  const base = join(root, defaultOutput);
  if (canRemoveDir(base)) {
    return defaultOutput;
  }

  const stamp = new Date().toISOString().replace(/[:.]/g, '-').slice(0, 19);
  const fallback = `${defaultOutput}-${stamp}`;
  console.warn(`[prebuild] 输出目录被占用，改用: ${fallback}`);
  console.warn('[prebuild] 请先关闭正在运行的「影伴 PhotoMate」后再打包，可避免生成多个 release 目录。');
  return fallback;
}

function copyMobileApk(outputDir) {
  const apkSrc = join(root, '..', 'mobile', 'build', 'app', 'outputs', 'flutter-apk', 'app-release.apk');
  if (!existsSync(apkSrc)) {
    console.warn('[build] 未找到手机 APK，跳过复制。可先执行 mobile 端 flutter build apk');
    console.warn(`[build] 或手动将 app-release.apk 放到发布目录：${join(root, outputDir)}`);
    return;
  }

  const outputRoot = join(root, outputDir);
  copyFileSync(apkSrc, join(outputRoot, 'app-release.apk'));
  console.log(`[build] 已复制 APK 到: ${join(outputRoot, 'app-release.apk')}`);

  try {
    for (const entry of readdirSync(outputRoot, { withFileTypes: true })) {
      if (!entry.isDirectory()) continue;
      if (entry.name === 'win-unpacked' || entry.name.endsWith('-unpacked')) {
        copyFileSync(apkSrc, join(outputRoot, entry.name, 'app-release.apk'));
        console.log(`[build] 已复制 APK 到: ${join(outputRoot, entry.name, 'app-release.apk')}`);
      }
    }
  } catch (err) {
    const message = err instanceof Error ? err.message : String(err);
    console.warn(`[build] 复制到 unpacked 目录失败: ${message}`);
  }
}

async function main() {
  killLockingProcesses();
  await delay(1500);

  const outputDir = resolveOutputDir();

  console.log(`[build] 输出目录: ${outputDir}`);
  run('npm', ['run', 'typecheck']);
  run('npx', ['vite', 'build']);
  run('npx', ['electron-builder', '--win', `--config.directories.output=${outputDir}`]);
  copyMobileApk(outputDir);
}

main().catch((err) => {
  console.error(err);
  process.exit(1);
});
