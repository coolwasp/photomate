# PhotoMate (影伴)

**English** | [简体中文](README.zh-CN.md)

Local peer-to-peer photo and video transfer for phone and PC — **original quality**, no cloud, no compression.

Licensed under the [MIT License](LICENSE).

---

## Documentation

| Component | English | 简体中文 |
|-----------|---------|----------|
| **PC desktop** (`desktop-go/`) | [README.md](desktop-go/README.md) | [README.zh-CN.md](desktop-go/README.zh-CN.md) |
| **Mobile app** (`mobile/`) | [README.md](mobile/README.md) | [README.zh-CN.md](mobile/README.zh-CN.md) |

Additional docs in [`docs/`](docs/):

| File | Description |
|------|-------------|
| [FEATURES.md](docs/FEATURES.md) | Product features |
| [PROTOCOL_V2.md](docs/PROTOCOL_V2.md) | Protocol v2 specification |
| [INTEGRATION.md](docs/INTEGRATION.md) | End-to-end integration testing |
| [DEPLOY.md](docs/DEPLOY.md) | Deployment notes (legacy Electron sections) |
| [IOS_USB.md](docs/IOS_USB.md) | iOS USB notes |

---

## Repository layout

```
PhotoMate/
├── desktop-go/          # PC client (Go + Fyne) — active
├── mobile/              # Flutter app (Android / iOS)
├── packages/
│   ├── protocol/        # Shared protocol (Dart + TypeScript)
│   └── protocol-go/     # Protocol v2 (Go / TLV)
├── desktop/             # Legacy Electron + Vue (reference only)
├── docs/
├── scripts/             # Build & test scripts
├── LICENSE
└── README.md
```

---

## Quick start

### Requirements

| Component | Requirements |
|-----------|--------------|
| PC (`desktop-go`) | Go 1.22+, MinGW/gcc (Fyne CGO), Windows recommended |
| Mobile | Flutter 3.22+, Android SDK / Xcode |
| Legacy PC (`desktop/`) | Node.js 18+, npm 9+ |

### Build PC desktop (recommended)

```powershell
.\scripts\build-desktop-go.ps1
```

Output: `desktop-go/PhotoMate.exe` — details in [desktop-go/README.md](desktop-go/README.md).

### Build mobile APK

```bash
cd mobile
flutter pub get
flutter build apk --release
```

Details in [mobile/README.md](mobile/README.md).

### Full build (desktop + APK)

```powershell
.\scripts\build-all.ps1
.\scripts\build-all.ps1 -SkipMobile   # desktop only
```

---

## Highlights

- **Zero cloud** — LAN or USB only; no upload to third-party servers
- **Lossless** — original files and EXIF preserved
- **Resume & dedup** — chunked transfer, SHA256 skip for existing files
- **Auto archive** — PC saves to `YYYY/MM/` folders
- **Protocol v2** — signal port 52889 + data port 52892 (see [PROTOCOL_V2.md](docs/PROTOCOL_V2.md))

---

## License

This project is released under the [MIT License](LICENSE).
The MIT‑license applies only to source code.
The coolwasp logo, PhotoMate (影伴) logo, project names are trademarks, not licensed under MIT.
You may not use these trademarks without prior written permission.