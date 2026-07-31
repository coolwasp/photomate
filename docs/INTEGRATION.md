# 影伴 PhotoMate — 两端联调说明

## 一、协议对齐

移动端 (Dart) 与桌面端 (TypeScript) 共用同一套协议定义：

| 项目 | 路径 |
|------|------|
| Dart 协议 | `packages/protocol/lib/` |
| TypeScript 协议 | `packages/protocol/typescript/` |

### 端口规范

| 端口 | 协议 | 用途 |
|------|------|------|
| 52888 | UDP | 双向广播设备发现 |
| 52889 | TCP | 文件传输主通道 |
| 52890 | TCP | USB MTP 备用通道 |

### 消息格式

控制消息：JSON + `\n` 分隔
文件数据：`[4字节头长][JSON头][二进制块]`

---

## 二、自动化测试脚本

无需启动 App 即可验证协议与网络层：

```powershell
# Windows 一键联调测试
.\scripts\run-integration-tests.ps1

# 分项测试
node scripts/test-protocol.mjs          # 协议编解码
node scripts/test-discovery.mjs         # 监听发现包
node scripts/test-discovery.mjs --broadcast  # 模拟广播
node scripts/test-transfer.mjs --server      # 模拟 PC 服务端
node scripts/test-transfer.mjs --client      # 模拟手机客户端
```

```bash
# Linux/macOS
node scripts/test-protocol.mjs
bash scripts/build-all.sh
```

## 三、联调步骤（手动）

### Step 1: 启动桌面端

```bash
cd desktop
npm install
npm run dev
```

验证：
- [ ] 窗口显示「等待连接」
- [ ] 控制台无报错
- [ ] 本机 IP 正确显示

### Step 2: 启动移动端

```bash
cd mobile
flutter pub get
flutter run
```

验证：
- [ ] App 显示「正在寻找电脑...」
- [ ] 3-5 秒内变为「已连接」
- [ ] 显示电脑设备名称

### Step 3: 测试发现握手

观察桌面端 DevTools Console：
```
device:found { deviceId, deviceName, platform: "android"|"ios" }
device:connected { ... handshake response }
```

### Step 4: 测试文件传输

1. 手机选择 1-2 张测试照片
2. 点击「开始传输」
3. 桌面端应显示进度条
4. 完成后检查备份目录

验证清单：
- [ ] 进度百分比实时更新
- [ ] 文件保存到 `年/月/` 子目录
- [ ] 文件大小与手机端一致 (无损)
- [ ] 图片 EXIF 信息完整 (可用 exiftool 验证)

### Step 5: 测试断点续传

1. 选择一个大视频文件 (>50MB)
2. 传输到 50% 时关闭手机 App
3. 重新打开 App 并再次传输同一文件
4. 验证从 50% 处继续

### Step 6: 测试增量备份

1. 首次传输若干照片
2. 点击「只传最近7天的新照片」
3. 验证已传文件不在列表中

---

## 三、消息流时序

```
手机 (Client)                    电脑 (Server)
     |                                |
     |--- UDP Broadcast ------------->|  (发现)
     |<-- UDP Broadcast --------------|  (发现)
     |                                |
     |--- TCP Connect --------------->|
     |--- handshake ----------------->|
     |<-- handshake ------------------|
     |                                |
     |--- file_list ----------------->|
     |--- file_start ---------------->|
     |--- file_chunk (binary) ------->|
     |--- file_chunk (binary) ------->|
     |    ...                         |
     |--- file_chunk (last) --------->|
     |<-- transfer_progress ----------|  (可选)
     |                                |
     |--- transfer_complete --------->|
```

---

## 四、调试工具

### 网络抓包
```bash
# 监听 UDP 发现
tcpdump -i any udp port 52888

# 监听 TCP 传输
tcpdump -i any tcp port 52889
```

### Flutter 日志
```bash
flutter run --verbose
# 过滤: adb logcat | grep -i photomate
```

### Electron 日志
开发模式自动打开 DevTools，查看 Console 和 Network。

---

## 五、已知限制与后续优化

| 项目 | 当前状态 | 计划 |
|------|----------|------|
| USB MTP 传输 | 检测 + 通知 | 完整 MTP 协议实现 |
| iOS 后台传输 | 基础 Workmanager | BGProcessingTask |
| 多设备同时传 | 单连接 | 连接池 |
| 传输加密 | 明文局域网 | TLS 可选层 |
| AI 筛选联动 | 打开文件夹 | 对接具体 AI 工具 API |

---

## 六、协议版本兼容

当前协议版本: **v1**

握手消息中包含 `version` 字段，不兼容版本会拒绝连接。
两端升级时需同步更新 `packages/protocol/` 中的版本号。
