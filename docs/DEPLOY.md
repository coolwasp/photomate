# 影伴 PhotoMate — 运行部署文档

## 一、环境准备

### 通用要求
- Git
- 手机和电脑处于同一 WiFi 局域网

### PC 桌面端
| 工具 | 版本 | 说明 |
|------|------|------|
| Node.js | 18+ | 推荐 LTS |
| npm | 9+ | 随 Node 安装 |

### 移动端
| 工具 | 版本 | 说明 |
|------|------|------|
| Flutter | 3.22+ | `flutter doctor` 无报错 |
| Android Studio | 最新 | Android 构建 |
| Xcode | 15+ | iOS 构建 (仅 macOS) |

---

## 二、PC 桌面端部署

### 2.1 开发模式运行

```bash
cd desktop
npm install
npm run dev
```

启动后会自动：
1. 打开 Electron 窗口
2. 在 UDP 52888 端口广播设备发现
3. 在 TCP 52889 端口监听文件接收
4. 默认备份目录：`图片/影伴备份/年/月/`

### 2.2 生产打包

```bash
# Windows
npm run build:win

# macOS
npm run build:mac
```

安装包输出在 `desktop/release/` 目录。

### 2.3 防火墙设置

首次运行需允许以下端口：
- **UDP 52888** — 设备发现
- **TCP 52889** — 文件传输

Windows: 控制面板 → Windows Defender 防火墙 → 允许应用

---

## 三、移动端部署

### 3.1 初始化 (首次)

```bash
cd mobile
flutter pub get
```

如缺少平台文件，执行：
```bash
flutter create . --org com.photomate --project-name photomate
```

### 3.2 Android 运行

```bash
# 连接 Android 手机并开启 USB 调试
flutter devices
flutter run
```

或直接构建 APK：
```bash
flutter build apk --release
# 输出: build/app/outputs/flutter-apk/app-release.apk
```

### 3.3 iOS 运行 (macOS)

```bash
cd ios && pod install && cd ..
flutter run -d ios
```

### 3.4 权限说明

| 权限 | 用途 |
|------|------|
| 相册读取 | 选择照片和视频 |
| 本地网络 | WiFi 自动发现电脑 |
| 通知 | 后台传输进度 |
| 后台运行 | 断点续传 |

---

## 四、使用流程

1. **电脑端**：启动 PhotoMate 桌面应用，保持运行
2. **手机端**：打开「影伴」App，等待自动连接（同 WiFi）
3. **选择文件**：点击「选择照片和视频」，勾选要传的文件
4. **一键传输**：点击「开始传输」或首页「一键传输」
5. **查看备份**：传输完成后，电脑端点击「查看备份文件夹」

### 增量备份
- 点击「只传最近7天的新照片」自动筛选增量
- 已传输文件不会重复发送

### USB 有线模式
- 插入数据线后自动检测（Android 需开启 USB 调试）
- 网络中断时自动切换到 USB 通道

---

## 五、目录结构

```
PhotoMate/
├── packages/protocol/     # 共享通信协议
├── mobile/                # Flutter 移动端
├── desktop/               # Electron 桌面端
└── docs/                  # 文档
```

---

## 六、隐私与安全

- ✅ 全程本地点对点传输，数据不经过任何服务器
- ✅ 无数据上报、无云端上传、无隐私采集
- ✅ 无第三方 SDK 追踪
- ✅ 传输文件原样保存，不压缩不转码
- ✅ EXIF 元数据完整保留

---

## 七、常见问题

**Q: 手机找不到电脑？**
- 确认手机和电脑在同一 WiFi
- 检查防火墙是否放行 52888/52889 端口
- iOS 需在设置中允许「本地网络」权限

**Q: 传输中断了怎么办？**
- 重新连接后会自动从断点续传
- 进度保存在 `.photomate_resume.json`

**Q: 备份文件存在哪里？**
- 默认：`用户目录/Pictures/影伴备份/年/月/`
- 可在桌面端「更改位置」自定义

**Q: 如何联动 AI 筛选？**
- 传输完成后点击「AI 智能筛选照片」
- 会打开备份文件夹，配合本地 AI 工具使用
