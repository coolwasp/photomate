# PhotoMate Protocol

两端互通的 TCP/UDP 通信协议定义。

- **发现端口**: 52888 (UDP 广播)
- **传输端口**: 52889 (TCP)
- **MTP 备用端口**: 52890

## 消息格式

所有控制消息为 JSON + `\n` 分隔，文件数据为二进制块。

```json
{"type":"handshake","version":1,"deviceName":"iPhone","deviceId":"xxx","platform":"ios"}
```

## 消息类型

| type | 方向 | 说明 |
|------|------|------|
| handshake | 双向 | 设备握手 |
| device_list | PC→Mobile | 已发现设备列表 |
| file_list | Mobile→PC | 待传文件清单 |
| file_start | Mobile→PC | 开始传单个文件 |
| file_chunk | 双向 | 文件数据块 (header JSON + binary) |
| file_complete | 双向 | 单文件完成确认 |
| resume_request | 双向 | 断点续传请求 |
| transfer_progress | 双向 | 进度同步 |
| ping / pong | 双向 | 心跳保活 |
| archive_notify | PC→Mobile | 归档完成通知 |
