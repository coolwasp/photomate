# 影伴 PhotoMate — iOS USB 有线传输方案调研

> 调研日期：2025-05 | 适用版本：PhotoMate v1.1+

## 一、问题定义

PhotoMate 传输模型：

```
手机 (TCP Client) ──connect──► 电脑 (TCP Server :52889)
```

Android USB 通过 `adb reverse tcp:52889 tcp:52889` 实现：手机连 `127.0.0.1:52889` 即到达电脑服务。

**iOS 没有 adb reverse 等价 API**（非越狱设备无法开放任意 TCP 监听端口给 USB 转发）。

---

## 二、方案对比

| 方案 | 原理 | 是否需要越狱 | 跨平台 | PhotoMate 采用 |
|------|------|-------------|--------|----------------|
| **A. WiFi 局域网** | 同 WiFi UDP 发现 + TCP 直传 | 否 | ✅ | ✅ 主通道 |
| **B. adb reverse 类** | 设备 localhost → 主机 | — | 仅 Android | ✅ Android USB |
| **C. iproxy (libimobiledevice)** | 主机 localhost → 设备端口 | 否 | macOS/Linux/Win* | ⚠️ 辅助 |
| **D. go-ios forward** | 同 iproxy，iOS 17+ 隧道 | 否 | ✅ | ⚠️ 可选依赖 |
| **E. USB 网卡 / 热点** | iPhone USB 共享网络获 IP | 否 | 部分 | ⚠️ 自动检测 |
| **F. WiFi 同步 + iproxy -n** | 已配对设备走网络隧道 | 否 | macOS/Win | ✅ 降级通道 |
| **G. MultipeerConnectivity** | Apple P2P 框架 | 否 | 仅 Apple | 📋 后续版本 |
| **H. 反向架构 (手机当 Server)** | PC 通过 iproxy 连手机 | 否 | 需改协议 | 📋 未采用 |

\* Windows 需安装 [iTunes](https://www.apple.com/itunes/) 或 [Apple 设备支持](https://support.apple.com/kb/HT210181) 以提供 usbmuxd。

---

## 三、推荐架构（当前实现）

```
┌─────────────────────────────────────────────────────────────┐
│                     iOS 传输优先级                           │
├─────────────────────────────────────────────────────────────┤
│  1. WiFi 同网段          →  TCP 直连 PC IP:52889   [默认]    │
│  2. USB + WiFi 同步      →  iproxy -n 52889:52889  [降级]    │
│  3. USB + 网卡 IP        →  检测 Apple USB 网卡 IP  [辅助]    │
│  4. 纯 USB 无网络        →  提示开启 WiFi 或 WiFi 同步        │
└─────────────────────────────────────────────────────────────┘
```

### 3.1 iproxy 方向说明（重要）

```bash
# iproxy LOCAL:DEVICE
# 含义：连接 PC 的 localhost:LOCAL → 转发到 iPhone 的 DEVICE 端口
iproxy 52889:52889
```

这是 **PC → iPhone** 方向，与 PhotoMate 默认 **iPhone → PC** 相反。

因此 iproxy **不能**像 adb reverse 一样让手机连 127.0.0.1 找到 PC 服务。

**正确用法（PhotoMate 降级方案）**：

- 前提：iPhone 已开启 **WiFi 同步**（设置 → 通用 → 隔空播放与连续互通 → 或 Finder/iTunes 中启用 WiFi 同步）
- PC 执行：`iproxy -n -l 52889:52889`（网络配对设备）
- iPhone 仍通过 **WiFi IP** 连接 PC（物理 USB 仅用于充电/保持配对）

### 3.2 go-ios（iOS 17+ 推荐可选依赖）

```bash
# 安装
# macOS/Linux: brew install go-ios  或 go install github.com/danielpaulus/go-ios@latest
# Windows: 从 GitHub Releases 下载 ios.exe

ios list                              # 列出 USB 设备
ios forward 52889 52889               # 端口转发（同 iproxy）
ios tunnel start                      # iOS 17+ 需管理员，创建 USB 隧道
```

PhotoMate 桌面端会自动检测 `ios` / `iproxy` / `idevice_id` 是否在 PATH 中。

### 3.3 USB 网卡 IP 检测（Windows/macOS）

iPhone 信任电脑后，部分系统会出现 Apple Mobile Device Ethernet / RNDIS 网卡：

- PhotoMate 会扫描网卡名称含 `Apple`、`iPhone`、`RNDIS` 的接口
- 若发现私有 IP（如 192.168.x.x），将其加入 UDP 发现广播
- iPhone 在同 USB 虚拟网络下可直连该 IP

---

## 四、用户操作指南（宝妈版）

### iOS 推荐用法（零配置）

1. 手机和电脑连 **同一个 WiFi**
2. 打开影伴，自动连接
3. USB 线插着充电即可，**无需额外设置**

### iOS 无 WiFi 时（仅 USB）

1. 确保电脑已安装 **iTunes** 或 **Apple 设备支持**（Windows）
2. iPhone 插线 → 点 **信任此电脑**
3. 在 iPhone **设置 → 照片** 允许访问；保持 WiFi 同步开启（Finder/iTunes 中勾选）
4. 若仍无法连接，请 **开启手机热点** 或连接 WiFi（iOS 系统限制，纯 USB 文件通道需后续版本 Multipeer 框架）

### Android USB（完全自动）

1. 手机开启 **USB 调试**（开发者选项）
2. 插线即自动 `adb reverse`，WiFi 断了也能传

---

## 五、代码集成位置

| 文件 | 职责 |
|------|------|
| `desktop/electron/services/ios-usb-bridge.ts` | idevice/iproxy/go-ios 检测与隧道 |
| `desktop/electron/services/usb-mtp.ts` | Android adb + iOS 桥接调度 |
| `desktop/electron/services/usb-network.ts` | Apple USB 网卡 IP 扫描 |
| `mobile/lib/data/services/discovery_service.dart` | 多 IP 发现包解析 |
| `docs/IOS_USB.md` | 本文档 |

---

## 六、后续路线图

| 版本 | 计划 |
|------|------|
| v1.2 | MultipeerConnectivity 纯 USB/WiFi 直连（无需同网段） |
| v1.3 | iOS Network Extension 后台传输 |
| v2.0 | 反向 USB 拉取模式（PC 通过 iproxy 主动 pull） |

---

## 七、参考链接

- [libimobiledevice / libusbmuxd](https://github.com/libimobiledevice/libusbmuxd)
- [go-ios](https://github.com/danielpaulus/go-ios)
- [iproxy 手册](https://github.com/libimobiledevice/libusbmuxd/blob/master/docs/iproxy.1)
- [Apple 设备 Windows 支持](https://support.apple.com/kb/HT210181)
