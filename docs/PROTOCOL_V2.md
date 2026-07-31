# PhotoMate 协议 v2

## 端口

| 用途 | 端口 |
|------|------|
| UDP 发现 | 52888 |
| 信令通道 | 52889 |
| 数据通道 | 52892 |
| APK 下载 | 52891 |

## 帧格式（信令）

```
[4 字节 payload 长度 BE][2 字节类型 BE][payload]
```

元数据 payload 为 JSON；数据通道分片帧 payload 结构：

```
[BatchID 16B][FileID 16B][分片序号 4B BE][SHA256 32B][二进制数据]
```

ID 映射：`SHA256(id)[0:16]`

## 分片大小

- 图片 / 小文件：64 KB
- 视频 / 大文件（>10MB）：4 MB

## 状态机

1. **SESSION_HANDSHAKE** — 交换设备信息、SessionToken、分片配置
2. **BATCH_TASK_INIT** — 批量元数据、秒传跳过列表、缺失分片表
3. **TRANSFER_RUNNING** — 数据通道发送分片，信令通道 CHUNK_ACK
4. **FILE_MERGE_VERIFY** — 分片拼接 + SHA256 校验
5. **BATCH_FINISH_*** — 汇总成功/跳过/失败
6. **SESSION_CLOSED** — 心跳超时或正常关闭

## 持久化

- PC：BoltDB（`.photomate_v2.bolt`）+ 分片目录 `.parts/{batchId}/{fileId}/`
- 手机（规划）：SQLite batch_task + file_upload_bitmap

## 控制信令

`MsgControl` JSON：`{ "batchId", "action": "pause"|"resume"|"cancel" }`
