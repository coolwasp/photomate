# PhotoMate Desktop (Go + Fyne)

**English** | [简体中文](README.zh-CN.md)

PhotoMate PC client built with **Go** and **Fyne**. It replaces the legacy Electron app and implements **Protocol v2** (separate signal/data channels, chunked resume, hash deduplication).

Local peer-to-peer transfer only — no cloud, no compression.

---

## Features

| Area | Details |
|------|---------|
| Discovery | UDP broadcast on port **52888** (`PHOTOMATE_DISCOVER_v2`) |
| Transfer | Signal TCP **52889** + data TCP **52892**, parallel streams |
| Resume | BoltDB chunk state, `.part` files on disk |
| Dedup | SHA256 index — skip files already on PC |
| Archive | `Pictures/PhotoMate Backup/YYYY/MM/` (configurable) |
| USB (Android) | adb reverse auto-mapping when USB debugging is enabled |
| APK install | HTTP download on port **52891** (QR code in app) |
| UI | Transfer progress, network/adb diagnostics, localized (EN / 简中 / 繁中 / ES / JA) |
| Firewall | Auto rule setup on Windows (admin may be required) |

---

## Requirements

| Tool | Version | Notes |
|------|---------|-------|
| Go | 1.22+ | [go.dev/dl](https://go.dev/dl/) |
| C compiler | MinGW-w64 | Required for Fyne (CGO) — TDM-GCC or MSYS2 `pacman -S mingw-w64-x86_64-gcc` |
| OS | Windows (primary) | Firewall/adb scripts target Windows; other OS builds with limited firewall support |

Ensure `go` and `gcc` are on `PATH`.

---

## Quick start

### Build from source

```powershell
cd desktop-go
go mod tidy
go build -ldflags "-H=windowsgui" -o PhotoMate.exe ./cmd/photomate
```

Or use the repo script (also copies a release APK if present):

```powershell
cd ..
.\scripts\build-desktop-go.ps1
```

Output: `desktop-go/PhotoMate.exe`

Place `photomate.apk` next to the executable to enable **Install mobile app** (QR URL: `http://<pc-ip>:52891/photomate.apk`).

### Run

1. Start `PhotoMate.exe`.
2. On your phone, open PhotoMate, connect via the same Wi‑Fi (or USB with debugging).
3. Select photos and tap **Transfer**.

Default backup folder: `%USERPROFILE%\Pictures\影伴备份` (editable in the app).

Config and logs: `%USERPROFILE%\.photomate\` (`config.json`, `logs/transfer.log`).

---

## Network ports

| Port | Protocol | Purpose |
|------|----------|---------|
| 52888 | UDP | Device discovery |
| 52889 | TCP | Signal / handshake / batch control |
| 52892 | TCP | Data chunks |
| 52891 | TCP | APK HTTP download |

If Wi‑Fi transfer fails on first run:

- Right-click `PhotoMate.exe` → **Run as administrator**, or
- Run `scripts/setup-firewall.ps1` from the repo root.

---

## USB transfer (Android)

USB requires **USB debugging** (MTP alone is not enough).

1. Enable **Developer options → USB debugging** on the phone.
2. Set USB mode to **File transfer / MTP**.
3. Optional: bundle adb — extract [Platform Tools](https://developer.android.com/tools/releases/platform-tools) into `desktop-go/tools/platform-tools/` (see `tools/platform-tools/README.txt`).
4. In the app, open **Network details** → **Restart adb** if needed.

The desktop polls adb and sets up `adb reverse` for ports 52889/52892. Check status in the transfer card and **Network details** dialog.

Setup helper:

```powershell
.\desktop-go\scripts\setup-adb.ps1
```

---

## Project layout

```
desktop-go/
├── cmd/photomate/           # Entry point
├── internal/
│   ├── app/                 # Fyne UI, dialogs, i18n wiring
│   ├── transfer/            # v2 coordinator (signal + data)
│   ├── discovery/           # UDP broadcast / listen
│   ├── store/               # BoltDB chunk persistence
│   ├── archive/             # Year/month archive paths
│   ├── syncindex/           # SHA256 dedup index
│   ├── adb/                 # adb path resolution & diagnostics
│   ├── usb/                 # USB/adb reverse maintenance
│   ├── firewall/            # Windows firewall rules
│   ├── i18n/locales/        # UI + log translation JSON
│   └── logx/                # Structured transfer log
├── scripts/setup-adb.ps1
└── tools/platform-tools/    # Optional bundled adb
```

Shared protocol: `../packages/protocol-go/` (TLV frames, message types).

Protocol lifecycle:

```
SESSION_HANDSHAKE → BATCH_TASK_INIT → TRANSFER_RUNNING
  → FILE_MERGE_VERIFY → BATCH_FINISH → SESSION_CLOSED
```

See [docs/PROTOCOL_V2.md](../docs/PROTOCOL_V2.md).

---

## Language

Use the **Language** selector in the footer. Choice is saved in `~/.photomate/config.json`. Transfer log lines are stored as i18n keys and displayed in the selected language.

---

## Relation to Electron (`desktop/`)

| | `desktop-go/` (current) | `desktop/` (legacy) |
|--|-------------------------|---------------------|
| Stack | Go + Fyne | Electron + Vue |
| Protocol | v2 (52889 + 52892) | v1 (52889 only) |
| Status | **Active development** | Reference only |

Mobile app uses **TransferServiceV2** when the PC advertises `protocolVersion: 2`.

---

## Troubleshooting

| Symptom | What to try |
|---------|-------------|
| Build fails on `go-gl` / CGO | Install MinGW; ensure `gcc` works |
| Phone not found | Same Wi‑Fi; disable AP isolation; check firewall |
| USB: connection refused | `adb devices` must show `device`; run **Restart adb** |
| adb not found | Install Platform Tools or set `ANDROID_HOME` |
| Transfer stuck | Open **Transfer log** on both sides |

Integration notes: [docs/INTEGRATION.md](../docs/INTEGRATION.md)

---

## Roadmap

- [ ] QUIC transport (weak networks)
- [ ] Local AI photo tools integration

Done in v2 migration:

- [x] Dual-channel TLV transfer + BoltDB resume
- [x] Mobile `TransferServiceV2` + SQLite chunk bitmap
- [x] USB adb reverse + UI status
- [x] Multi-stream upload (Wi‑Fi, up to 8)
- [x] UI i18n + localized logs
