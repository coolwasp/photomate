#!/usr/bin/env bash
# PhotoMate 全量打包脚本 (Windows PowerShell 版见 build-all.ps1)
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"

echo ""
echo "========================================"
echo "  影伴 PhotoMate 全量打包"
echo "========================================"
echo ""

# 1. 协议测试
echo "[1/4] 协议测试..."
node scripts/test-protocol.mjs

# 2. Desktop
echo ""
echo "[2/4] 打包桌面端..."
cd desktop
if [ ! -d node_modules ]; then
  npm install
fi
npm run typecheck
npx vite build
npx vite build --config vite.config.ts 2>/dev/null || true

if [[ "$(uname)" == "Darwin" ]]; then
  npx electron-builder --mac --publish never || echo "⚠️  macOS 打包需签名证书"
else
  npx electron-builder --linux --publish never 2>/dev/null || npx electron-builder --win --publish never || echo "⚠️  打包跳过"
fi
cd ..

# 3. Mobile Android
echo ""
echo "[3/4] 打包 Android APK..."
if command -v flutter &>/dev/null; then
  cd mobile
  flutter pub get
  flutter build apk --release
  if [[ -f build/app/outputs/flutter-apk/app-release.apk ]]; then
    cp -f build/app/outputs/flutter-apk/app-release.apk ../desktop-go/photomate.apk
    echo "  APK: desktop-go/photomate.apk"
  else
    echo "  APK: mobile/build/app/outputs/flutter-apk/app-release.apk"
  fi
  cd ..
else
  echo "  ⚠️  Flutter 未安装，跳过"
fi

# 4. Mobile iOS (macOS only)
echo ""
echo "[4/4] 打包 iOS..."
if [[ "$(uname)" == "Darwin" ]] && command -v flutter &>/dev/null; then
  cd mobile
  flutter build ios --release --no-codesign 2>/dev/null || echo "  ⚠️  iOS 需 Xcode"
  cd ..
else
  echo "  ⚠️  跳过 iOS（需 macOS + Xcode）"
fi

echo ""
echo "========================================"
echo "  打包完成"
echo "  桌面端: desktop/release/"
echo "  安卓端: mobile/build/app/outputs/flutter-apk/"
echo "========================================"
