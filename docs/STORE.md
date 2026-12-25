# Store listing

Everything Google Play asks for, in the order in which the Play Console asks for it. Each text has a button to copy it.

**Fits version 1.2.0.** With every version, read the texts against what's new, change what no longer fits, take new
pictures if a screen changed, and raise this number. The build stops if it differs from the app's version, or if a text is
too long for Google.

Every build of `main` puts all of it into one download, `paddlefish-google-play`: the app (`.aab`), the texts and the
pictures. `RELEASE.md` says where to find it.

## Create app

| | |
| --- | --- |
| App name | as below |
| Package name | `app.paddlefish`. It can never be changed |
| Default language | English (United States) |
| App or game | App |
| Free or paid | Free |

## Main store listing

### App name

```text
Paddlefish: PDF editor & sign
```

### Short description

```text
Read, sign, edit, scan and redact PDF documents on your own device.
```

### Full description

```text
Paddlefish is a PDF viewer and editor. Documents are opened, edited and saved on the device, without an internet connection.

READ
• Continuous scrolling, single pages, or two pages side by side
• Reader view: the text of a page in one column, in any size
• Search, chapters, bookmarks, and white, sepia and dark page colors

ANNOTATE
• Highlights, drawings, comments, shapes, stamps and pictures
• Every annotation can be changed later and appears in other PDF apps

FILL AND SIGN
• Forms with calculated totals and a calendar for dates
• Signatures drawn, typed or taken from a photo
• Completed forms can be locked before sending

EDIT
• Edit text directly on the page, with paragraphs that reflow
• Replace, move, resize and rotate pictures
• Correct the text of scanned pages

REDACT
• Finds phone, card and ID numbers, addresses and dates of birth
• Redacted content is deleted from the file, not only covered

SCAN
• Create PDFs from paper, with the camera or from existing photos
• Text recognition makes scans searchable

PAGES AND TOOLS
• Reorder, rotate, crop, add, delete and split pages
• Combine files, compress, and add page numbers or a watermark
• Set a password, remove hidden data, save pages as pictures

PRIVACY
• No account, and no permission to use the internet
• Documents remain on the device unless shared
• The source code is public

Languages: Deutsch, English, Español, Français, Bahasa Indonesia, Italiano, Nederlands, Polski, Português (Brasil), Türkçe
```

### Other languages

[`store/translations.txt`](../store/translations.txt) has the name and both descriptions in Spanish, Portuguese, French,
German, Italian, Dutch, Polish, Indonesian and Turkish. The build adds the other kinds of English, and Spanish for the United
States, and puts them all into one file, `5 Translations.txt`. In the store listing, choose
**Import translations with AI**, upload the file, and compare what Google filled in with the file before saving. Change it
whenever the English text changes; the build stops if a point is missing or a text is too long. The pictures stay English.

The texts are neutral and impersonal in every language: no "you", no promises. They use the words of the app in that
language. For Portugal the app speaks the Portuguese of Brazil, as the last line says.

### Pictures

| The Play Console asks for | Take |
| --- | --- |
| App icon | [`store/icon.png`](../store/icon.png) |
| Feature graphic | [`store/feature.png`](../store/feature.png) |
| Phone screenshots | all in [`store/phone`](../store/phone) |
| Foldable screenshots | all in [`store/foldable`](../store/foldable) |
| 7-inch tablet screenshots | all in [`store/tablet-7`](../store/tablet-7) |
| 10-inch tablet screenshots | all in [`store/tablet-10`](../store/tablet-10) |
| Desktop screenshots | the same as for 10-inch tablets |
| Video, Android XR | nothing. We have no video, and the app isn't made for glasses |

If it asks what the feature graphic shows:

```text
Paddlefish. Read, sign, edit, scan and redact PDF documents on your own device. Next to it, a quote with marks on it.
```

`tool/store/render.js` makes the pictures from real screens, and `tool/brand/render.js` the icon. Google wants no prices,
no "new" or "best", and no phones in them ([its rules](https://support.google.com/googleplay/android-developer/answer/9866151)).

## What's new

Comes from [`CHANGES.md`](CHANGES.md), the same words as on the website. The download has it the way the Play Console
wants it. Google allows 500 characters.

## Store settings

| | |
| --- | --- |
| Category | Productivity |
| Tags | PDF, document editor, signature, scanner: pick the closest that Google offers |
| Contact email | hello@paddlefish.app, the same as on the website. Everyone can see it |
| Website | https://www.paddlefish.app |
| Privacy policy | https://www.paddlefish.app/privacy |
| Price | Free. No purchases inside the app, no ads. Say so only in these fields: [Google wants no such words](https://support.google.com/googleplay/android-developer/answer/13393723) in the texts and pictures |

## App content

| | |
| --- | --- |
| Audience | 13 and over. Nothing in it is made for children |
| Content rating | Everyone: no violence, no gambling, nothing shared between users |
| Sign-in for the review | None is needed |
| Ads, advertising ID | No |
| News, health, finance or government app | No |
| Access to all files | Not asked for. Documents come from the system's file picker or from other apps |

### Data safety

Paddlefish itself collects and shares nothing. The scanner is Google's own (see [`PRIVACY.md`](PRIVACY.md)), and Google asks apps to
answer for it too, so the answers are:

| Question | Answer |
| --- | --- |
| Does the app collect or share any of the required types of data? | Yes, because of Google's scanner |
| Which? | App info and performance: diagnostics. Device or other IDs |
| Collected or shared? | Collected. Not shared |
| Required or optional? | Optional. Only when someone scans paper |
| Why? | Analytics (Google's, of its scanner) |
| Encrypted on the way? | Yes |
| Can people ask for it to be deleted? | No. Neither we nor the app hold it |
| Photos, files, text, location, contacts, messages | Not collected |

Check them against [Google's own list](https://developers.google.com/ml-kit/android-data-disclosure) when you submit.

## First release

1. Upload the `.aab` to a closed test. New personal developer accounts need 12 testers for 14 days first.
2. Under Play App Signing, choose **Change key** and give Google ours (`RELEASE.md`). Later it's too late.
3. Go through a real scan, sign, edit and redact on a phone from that test.
4. Then open it to everyone, a part at a time.
