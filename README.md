# Paddlefish

![Paddlefish](store/feature.png)

Read, mark up, sign and edit PDFs on Android and Windows. Free, with no accounts, ads or tracking. Your documents never
leave your device: the Android app doesn't even ask for internet access.

<p>
<img src="store/2-edit.jpg" width="24%" alt="Changing a paragraph on a phone">
<img src="store/3-sign.jpg" width="24%" alt="Signing a quote">
<img src="store/5-redact.jpg" width="24%" alt="A report on what was redacted">
<img src="store/6-private.jpg" width="24%" alt="The list of documents, in the dark theme">
</p>

- **Read** smoothly, with night paper, chapters, search and a reader view that turns any page into one easy column.
- **Mark up** with highlights, drawings, comments, shapes and stamps that other apps understand.
- **Fill in and sign** forms, with dates and sums worked out for you.
- **Edit** the text and pictures of a page, even of a scanned one.
- **Redact** for real: what you black out is deleted from the file, and checked.
- **Scan** paper, and find, copy and change the words in it.
- **Organize**, combine, split, lock, shrink and print.

**[www.paddlefish.app](https://www.paddlefish.app)** has the download, guides and help. What the app keeps and what it
doesn't is in [Privacy](docs/PRIVACY.md).

## Build

Needs Flutter 3.50 or newer.

```bash
flutter pub get
flutter test
flutter build apk --release       # Android
flutter build windows --release   # on Windows
```

Every push also builds both apps. Download them from the latest run on the Actions tab.

The website is in `site/`:

```bash
cd site && npm install
npm run dev                       # see it while changing it
npm test                          # build it, and open every page in a browser
```

## More

[Roadmap](docs/ROADMAP.md) · [Architecture](docs/ARCHITECTURE.md) · [Design](docs/DESIGN.md) ·
[Decisions](docs/DECISIONS.md) · [Releasing](docs/RELEASE.md) · [Store listing](docs/STORE.md) ·
[Backlog](docs/BACKLOG.md)
