# Paddlefish

Read, mark up, sign and edit PDFs on Android and Windows. Free, with no accounts, ads or tracking. Your documents never
leave your device: the Android app doesn't even ask for internet access.

**In development.** See [the roadmap](docs/ROADMAP.md) for what works today.

## Build

Needs Flutter 3.50 or newer.

```bash
flutter pub get
flutter test
flutter build apk --release       # Android
flutter build windows --release   # on Windows
```

Every push also builds both apps. Download them from the latest run on the Actions tab.

## More

[Architecture](docs/ARCHITECTURE.md) · [Design](docs/DESIGN.md) · [Decisions](docs/DECISIONS.md) · [Backlog](docs/BACKLOG.md)
