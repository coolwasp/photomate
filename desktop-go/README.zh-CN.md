# 影伴 PhotoMate 桌面端（Go + Fyne）

[English](README.md) | **简体中文**

使用 **Go + Fyne** 实现的 PC 客户端，替代原 Electron 版本，采用 **PhotoMate 协议 v2**（信令/数据双通道、分片断点续传、哈希秒传）。

纯本地点对点传输，不上云、不压缩。

---

## 功能概览

| 模块 | 说明 |
|------|------|
| 设备发现 | UDP **52888** 广播（`PHOTOMATE_DISCOVER_v2`） |
| 文件传输 | 信令 TCP **52889** + 数据 TCP **52892**，多路并行 |
| 断点续传 | BoltDB 记录分片状态，`.part` 临时文件落盘 |
| 增量备份 | SHA256 索引，已存在文件自动跳过 |
| 自动归档 | 默认 `图片/影伴备份/年/月/`（可改路径） |
| USB（Android） | 开启 USB 调试后自动 adb reverse |
| 安装手机 App | **52891** HTTP 下载 + 二维码（需同目录 APK） |
| 界面 | 传输进度、网络/adb 详情、多语言（英 / 简中 / 繁中 / 西 / 日） |
| 防火墙 | Windows 下尝试自动添加入站规则（可能需要管理员） |

---

## 环境要求

| 工具 | 版本 | 说明 |
|------|---------|------|
| Go | 1.22+ | [go.dev/dl](https://go.dev/dl/) |
| C 编译器 | MinGW-w64 | Fyne 需要 CGO — TDM-GCC 或 MSYS2：`pacman -S mingw-w64-x86_64-gcc` |
| 系统 | 以 Windows 为主 | 防火墙/adb 脚本面向 Windows；其他系统可编译但防火墙能力有限 |

请确认 `go`、`gcc` 已在 PATH 中。

---

## 快速开始

### 源码编译

```powershell
cd desktop-go
go mod tidy
go build -ldflags "-H=windowsgui" -o PhotoMate.exe ./cmd/photomate
```

或使用仓库脚本（若已有 release APK 会复制到 exe 同目录）：

```powershell
cd ..
.\scripts\build-desktop-go.ps1
```

产物：`desktop-go/PhotoMate.exe`

将 `photomate.apk` 放在 exe 同目录，即可使用「安装手机端 App」二维码下载（地址形如 `http://电脑IP:52891/photomate.apk`）。

### 使用步骤

1. 运行 `PhotoMate.exe`。
2. 手机打开影伴，连接同一 WiFi（或 USB 调试有线连接）。
3. 选择照片后点击「一键传输」。

默认备份目录：`%USERPROFILE%\Pictures\影伴备份`（可在界面更改）。

配置与日志：`%USERPROFILE%\.photomate\`（`config.json`、`logs/transfer.log`）。

---

## 网络端口

| 端口 | 协议 | 用途 |
|------|------|------|
| 52888 | UDP | 设备发现 |
| 52889 | TCP | 信令 / 握手 / 批次控制 |
| 52892 | TCP | 数据分片 |
| 52891 | TCP | APK HTTP 下载 |

WiFi 传图若被防火墙拦截：

- 右键 `PhotoMate.exe` → **以管理员身份运行**，或
- 在仓库根目录执行 `scripts/setup-firewall.ps1`。

---

## USB 有线传输（Android）

需开启 **USB 调试**（仅 MTP 不够）。

1. 手机：**开发者选项 → USB 调试**。
2. USB 连接模式选 **文件传输 / MTP**。
3. 可选：将 [Platform Tools](https://developer.android.com/tools/releases/platform-tools) 解压到 `desktop-go/tools/platform-tools/`（见该目录 `README.txt`）。
4. 应用中打开 **网络详情**，必要时点击 **重启 adb 服务**。

桌面端会轮询 adb 并为 52889/52892 建立 reverse。状态见传输卡片与 **网络详情**。

辅助脚本：

```powershell
.\desktop-go\scripts\setup-adb.ps1
```

---

## 目录结构

```
desktop-go/
├── cmd/photomate/           # 程序入口
├── internal/
│   ├── app/                 # Fyne 主界面与对话框
│   ├── transfer/            # v2 传输协调器
│   ├── discovery/           # UDP 发现
│   ├── store/               # BoltDB 分片持久化
│   ├── archive/             # 年月归档
│   ├── syncindex/           # SHA256 秒传索引
│   ├── adb/                 # adb 路径与诊断
│   ├── usb/                 # USB reverse 维护
│   ├── firewall/            # Windows 防火墙
│   ├── i18n/locales/        # 界面与日志翻译
│   └── logx/                # 结构化传输日志
├── scripts/setup-adb.ps1
└── tools/platform-tools/    # 可选内置 adb
```

共享协议：`../packages/protocol-go/`。

协议生命周期：

```
SESSION_HANDSHAKE → BATCH_TASK_INIT → TRANSFER_RUNNING
  → FILE_MERGE_VERIFY → BATCH_FINISH → SESSION_CLOSED
```

详见 [docs/PROTOCOL_V2.md](../docs/PROTOCOL_V2.md)。

---

## 多语言

底部 **语言** 下拉框切换界面与日志显示语言，选择保存在 `~/.photomate/config.json`。传输日志以 i18n 键写入，查看时按当前语言翻译。

---

## 与 Electron 版（`desktop/`）关系

| | `desktop-go/`（当前） | `desktop/`（遗留） |
|--|----------------------|-------------------|
| 技术栈 | Go + Fyne | Electron + Vue |
| 协议 | v2（52889 + 52892） | v1（仅 52889） |
| 状态 | **主力开发** | 仅供参考 |

手机端发现 `protocolVersion: 2` 的 PC 后自动走 v2 传输。

---

## 常见问题

| 现象 | 处理建议 |
|------|----------|
| 编译报 CGO / go-gl 错误 | 安装 MinGW，确认 `gcc` 可用 |
| 找不到手机 | 同一 WiFi；关闭路由器 AP 隔离；检查防火墙 |
| USB：Connection refused | `adb devices` 需为 `device`；点 **重启 adb** |
| 找不到 adb | 安装 Platform Tools 或配置 `ANDROID_HOME` |
| 传输卡住 | 查看 PC 与手机 **传输日志** |

联调说明：[docs/INTEGRATION.md](../docs/INTEGRATION.md)

---

## 路线图

- [ ] QUIC 传输层（弱网优化）
- [ ] 本地 AI 选图工具联动

v2 迁移已完成：

- [x] 双通道 TLV + BoltDB 断点
- [x] 手机端 V2 传输 + SQLite 分片位图
- [x] USB adb reverse 与 UI 状态
- [x] WiFi 多流并行（最多 8 路）
- [x] 界面与日志国际化
