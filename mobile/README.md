# PhotoMate Mobile (Flutter)

**English** | [简体中文](README.zh-CN.md)

Android / iOS client for **PhotoMate** — wireless or USB transfer of photos and videos to the PC at **original quality**, with resume and hash-based skip.

Pairs with the **Go desktop app** (`desktop-go/`) over **Protocol v2**.

---

## Features

| Area | Details |
|------|---------|
| Gallery | Album picker, multi-select, date grouping |
| Discovery | Auto-find PC on LAN (UDP 52888) |
| USB | Android wired path via adb reverse when PC USB service is active |
| Transfer | v2 chunked upload, parallel streams (Wi‑Fi up to 8) |
| Resume | SQLite chunk bitmap + local state store |
| Dedup | SHA256 pre-check; PC skips files already archived |
| Progress | Prepare hash progress, transfer progress, reconnect hints |
| Background | WorkManager / notifications for long transfers |
| Logs | In-app transfer log (`photomate_transfer.log`) |

---

## Requirements

| Tool | Version |
|------|---------|
| Flutter | 3.22+ |
| Dart SDK | ≥ 3.3 (`pubspec.yaml`) |
| Android | SDK + device or emulator (primary target) |
| iOS | Xcode 15+ on macOS (optional) |

Run `flutter doctor` and fix reported issues before building.

---

## Quick start

```bash
cd mobile
flutter pub get
flutter run          # with a device connected
```

Release APK:

```bash
flutter build apk --release
```

Output: `build/app/outputs/flutter-apk/app-release.apk`

Copy this APK next to `PhotoMate.exe` on PC for QR-based install from the desktop app.

Verbose build (if Gradle seems stuck):

```bash
flutter clean
flutter pub get
flutter build apk --release -v
```

Repo-wide build (desktop + APK):

```powershell
cd ..
.\scripts\build-all.ps1
```

---

## Architecture

Clean-ish layering under `lib/`:

```
lib/
├── core/           # DI, theme, utils, device info
├── data/           # Repositories, services (discovery, transfer v2, connectivity)
├── domain/         # Entities, repository interfaces
└── presentation/   # Screens, widgets, Provider state
```

Key services:

| Service | Role |
|---------|------|
| `DiscoveryService` | Find PC, WiFi/USB mode, transport switch |
| `TransferServiceV2` | Protocol v2 handshake, batch init, chunk upload |
| `MediaRepository` | Albums, hashes, selection |
| `TransferProvider` | UI state, progress, reconnect |

Shared Dart protocol: `../packages/protocol/`.

---

## Connecting to PC

### Wi‑Fi

1. Phone and PC on the **same LAN** (no guest-network isolation).
2. Start **PhotoMate** on PC (`desktop-go`).
3. Open mobile app — status should show PC online → connected.
4. Select media → **Transfer**.

### USB (Android)

1. Enable **USB debugging** on the phone.
2. PC running `desktop-go` with adb ready (see [desktop README](../desktop-go/README.md)).
3. In app settings, prefer **USB** or **Auto** transport if available.
4. Confirm PC **Network details** shows USB ready.

---

## Protocol v2 (with `desktop-go`)

| Port | Role |
|------|------|
| 52888 UDP | Discovery |
| 52889 TCP | Signal |
| 52892 TCP | Data |

Flow: handshake → batch init → parallel chunks → merge on PC → complete.

Legacy Electron PC (v1) may still work via fallback `TransferService` when v2 is unavailable.

Details: [docs/PROTOCOL_V2.md](../docs/PROTOCOL_V2.md)

---

## Permissions

### Android (`AndroidManifest.xml`)

- Network, Wi‑Fi state
- Read media / photos (scoped storage)
- Notifications (transfer progress)
- Background work where applicable

### iOS (`Info.plist`)

- Photo library read
- Local network usage description

Grant album access when prompted on first launch.

---

## Logging & debug

- In-app: **Transfer log** screen
- File: app documents directory / `photomate_transfer.log`
- Build tag: see `TransferLogger.transferBuild` in `lib/core/utils/transfer_logger.dart` (match with log INIT line after reinstall)

---

## Testing

```bash
flutter test
```

Integration with PC: [docs/INTEGRATION.md](../docs/INTEGRATION.md)

---

## Related docs

| Doc | Content |
|-----|---------|
| [desktop-go/README.md](../desktop-go/README.md) | PC client build, USB, firewall |
| [docs/FEATURES.md](../docs/FEATURES.md) | Product features |
| [docs/INTEGRATION.md](../docs/INTEGRATION.md) | End-to-end testing |
| [docs/IOS_USB.md](../docs/IOS_USB.md) | iOS USB notes |

---

## Version

App version: see `pubspec.yaml` (`version:` field).

Protocol: **v2** when paired with `desktop-go`.
