# 影伴 PhotoMate 移动端（Flutter）

[English](README.md) | **简体中文**

Android / iOS 客户端 — 通过 WiFi 或 USB 将照片、视频 **原画质** 传到电脑，支持断点续传与哈希去重。

与 **Go 桌面端**（`desktop-go/`）配合使用 **PhotoMate 协议 v2**。

---

## 功能概览

| 模块 | 说明 |
|------|------|
| 相册 | 相册选择、多选、按日期浏览 |
| 发现 | 局域网自动发现 PC（UDP 52888） |
| USB | Android 有线传输（依赖 PC 端 adb reverse） |
| 传输 | v2 分片上传，WiFi 多路并行（最多 8 路） |
| 断点续传 | SQLite 分片位图 + 本地状态存储 |
| 秒传 | 传输前 SHA256 校验，PC 端已存在则跳过 |
| 进度 | 准备哈希进度、传输进度、重连提示 |
| 后台 | WorkManager / 通知（长时传输） |
| 日志 | 应用内传输日志（`photomate_transfer.log`） |

---

## 环境要求

| 工具 | 版本 |
|------|------|
| Flutter | 3.22+ |
| Dart SDK | ≥ 3.3（见 `pubspec.yaml`） |
| Android | SDK + 真机或模拟器（主要平台） |
| iOS | macOS + Xcode 15+（可选） |

构建前请运行 `flutter doctor` 并修复报错项。

---

## 快速开始

```bash
cd mobile
flutter pub get
flutter run          # 连接设备后运行
```

Release APK：

```bash
flutter build apk --release
```

产物：`build/app/outputs/flutter-apk/app-release.apk`

可将 APK 复制到 PC 端 `PhotoMate.exe` 同目录，通过桌面端二维码安装。

构建较慢或看似卡住时：

```bash
flutter clean
flutter pub get
flutter build apk --release -v
```

仓库一键构建（桌面 + APK）：

```powershell
cd ..
.\scripts\build-all.ps1
```

---

## 项目结构

`lib/` 分层架构：

```
lib/
├── core/           # 依赖注入、主题、工具类
├── data/           # 仓库与服务（发现、V2 传输、网络监测）
├── domain/         # 实体与仓库接口
└── presentation/   # 界面、组件、Provider 状态
```

核心服务：

| 服务 | 作用 |
|------|------|
| `DiscoveryService` | 发现 PC、WiFi/USB 模式、通道切换 |
| `TransferServiceV2` | v2 握手、批次初始化、分片上传 |
| `MediaRepository` | 相册、哈希计算、选图 |
| `TransferProvider` | UI 状态、进度、重连 |

共享协议包：`../packages/protocol/`。

---

## 连接电脑

### WiFi

1. 手机与 PC 处于 **同一局域网**（避免访客网络隔离）。
2. PC 运行 `desktop-go` 版影伴。
3. 打开手机 App，状态应显示 PC 在线 → 已连接。
4. 选图后点击 **一键传输**。

### USB（Android）

1. 手机开启 **USB 调试**。
2. PC 端 adb 就绪（见 [desktop-go 文档](../desktop-go/README.zh-CN.md)）。
3. App 内选择 **USB** 或 **自动** 传输模式（如有）。
4. 确认 PC **网络详情** 显示 USB 已就绪。

---

## 协议 v2（配合 desktop-go）

| 端口 | 用途 |
|------|------|
| 52888 UDP | 设备发现 |
| 52889 TCP | 信令 |
| 52892 TCP | 数据 |

流程：握手 → 批次初始化 → 并行分片 → PC 合并 → 完成。

旧版 Electron PC（v1）在无法使用 v2 时可能回退到 `TransferService`。

详见 [docs/PROTOCOL_V2.md](../docs/PROTOCOL_V2.md)。

---

## 权限说明

### Android（`AndroidManifest.xml`）

- 网络与 WiFi 状态
- 读取相册 / 媒体（分区存储）
- 通知（传输进度）
- 后台任务（如适用）

### iOS（`Info.plist`）

- 相册读取
- 本地网络使用说明

首次启动请允许相册访问。

---

## 日志与调试

- 应用内：**传输日志** 页面
- 文件：应用文档目录 / `photomate_transfer.log`
- 构建标识：见 `lib/core/utils/transfer_logger.dart` 中 `TransferLogger.transferBuild`（重装 APK 后在日志 INIT 行核对）

---

## 测试

```bash
flutter test
```

与 PC 联调：[docs/INTEGRATION.md](../docs/INTEGRATION.md)

---

## 相关文档

| 文档 | 内容 |
|------|------|
| [desktop-go/README.zh-CN.md](../desktop-go/README.zh-CN.md) | PC 端编译、USB、防火墙 |
| [docs/FEATURES.md](../docs/FEATURES.md) | 产品特性 |
| [docs/INTEGRATION.md](../docs/INTEGRATION.md) | 端到端联调 |
| [docs/IOS_USB.md](../docs/IOS_USB.md) | iOS USB 说明 |

---

## 版本

应用版本：见 `pubspec.yaml` 的 `version` 字段。

与 `desktop-go` 配对时使用 **协议 v2**。
