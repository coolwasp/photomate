# PhotoMate（影伴）

[English](README.md) | **简体中文**

手机与电脑 **原画质** 本地传输工具 — 点对点、不上云、不压缩。

遵循 [MIT License](LICENSE) 开源协议。

---

## 文档索引

| 模块 | English | 简体中文 |
|------|---------|----------|
| **PC 桌面端**（`desktop-go/`） | [README.md](desktop-go/README.md) | [README.zh-CN.md](desktop-go/README.zh-CN.md) |
| **手机端**（`mobile/`） | [README.md](mobile/README.md) | [README.zh-CN.md](mobile/README.zh-CN.md) |

更多文档见 [`docs/`](docs/)：

| 文件 | 说明 |
|------|------|
| [FEATURES.md](docs/FEATURES.md) | 产品特性 |
| [PROTOCOL_V2.md](docs/PROTOCOL_V2.md) | 协议 v2 说明 |
| [INTEGRATION.md](docs/INTEGRATION.md) | 端到端联调 |
| [DEPLOY.md](docs/DEPLOY.md) | 部署说明（含 Electron 遗留内容） |
| [IOS_USB.md](docs/IOS_USB.md) | iOS USB 说明 |

---

## 仓库结构

```
PhotoMate/
├── desktop-go/          # PC 客户端（Go + Fyne）— 主力
├── mobile/              # Flutter 移动端（Android / iOS）
├── packages/
│   ├── protocol/        # 共享协议（Dart + TypeScript）
│   └── protocol-go/     # 协议 v2（Go / TLV）
├── desktop/             # Electron 遗留版（仅供参考）
├── docs/
├── scripts/             # 构建与测试脚本
├── LICENSE
└── README.md
```

---

## 快速开始

### 环境要求

| 模块 | 要求 |
|------|------|
| PC（`desktop-go`） | Go 1.22+、MinGW/gcc（Fyne CGO），推荐 Windows |
| 手机端 | Flutter 3.22+、Android SDK / Xcode |
| 遗留 PC（`desktop/`） | Node.js 18+、npm 9+ |

### 编译 PC 桌面端（推荐）

```powershell
.\scripts\build-desktop-go.ps1
```

产物：`desktop-go/PhotoMate.exe` — 详见 [desktop-go/README.zh-CN.md](desktop-go/README.zh-CN.md)。

### 编译手机 APK

```bash
cd mobile
flutter pub get
flutter build apk --release
```

详见 [mobile/README.zh-CN.md](mobile/README.zh-CN.md)。

### 全量构建（桌面 + APK）

```powershell
.\scripts\build-all.ps1
.\scripts\build-all.ps1 -SkipMobile   # 仅桌面端
```

---

## 核心特性

- **纯本地** — 仅局域网或 USB，不上传第三方
- **无损传输** — 原文件与 EXIF 完整保留
- **断点续传 + 秒传** — 分片传输，SHA256 去重跳过
- **自动归档** — PC 端按年/月目录保存
- **协议 v2** — 信令 52889 + 数据 52892（见 [PROTOCOL_V2.md](docs/PROTOCOL_V2.md)）

---

## 许可证

本项目采用 [MIT License](LICENSE)。
MIT 协议仅适用于源代码。coolwasp 标识、影伴 / PhotoMate 标识、项目名称属于商标，不受 MIT 协议许可。
未经书面许可不得使用这些商标。