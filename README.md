# Paddlefish

![Paddlefish](store/feature.png)

Read, annotate, sign, edit and redact PDFs on Android and Windows. It all happens on your own device: the Android app
doesn't even ask for internet access.

<p>
<img src="store/phone/2-edit.jpg" width="24%" alt="Changing a paragraph on a phone">
<img src="store/phone/3-sign.jpg" width="24%" alt="Signing a quote">
<img src="store/phone/5-redact.jpg" width="24%" alt="A report on what was redacted">
<img src="store/phone/6-private.jpg" width="24%" alt="The list of documents, in the dark theme">
</p>

- **Read** smoothly, with dark pages, chapters, search and a reader view that turns any page into one easy column.
- **Annotate** with highlights, drawings, comments, shapes and stamps that other apps understand.
- **Fill in and sign** forms, with dates and sums worked out for you.
- **Edit** the text and pictures of a page, even of a scanned one.
- **Redact** for real: what you black out is deleted from the file, and checked.
- **Scan** paper, and find, copy and change the words in it.
- **Organize**, combine, split, lock, shrink and print.

**[www.paddlefish.app](https://www.paddlefish.app)** has the download, guides and help. What the app keeps and what it
doesn't is in the [privacy policy](docs/PRIVACY.md), the rest in the [terms of use](docs/TERMS.md).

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
