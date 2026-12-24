# Store listing

Everything Google Play asks for, in the order in which the Play Console asks for it. Each text has a button to copy it.

**Fits version 1.0.2.** With every version, read the texts against what's new, change what no longer fits, take new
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
Read, sign, edit, scan and redact PDFs, right on your own device.
```

### Full description

```text
Tap a PDF and it opens. Read it, sign it, fix a typo, or black out what nobody else should see.

Paddlefish brings what you'd expect from a big desktop program to your phone. Nothing is uploaded for it: the Android app doesn't even have permission to go online.

READ
• Smooth scrolling, pages side by side, warm and night paper
• Reader view turns a page into one easy column of text
• Search, chapters, bookmarks, and a way back after every jump

MARK UP
• Highlight, underline, draw, comment, add shapes, stamps and pictures
• Everything can be changed or undone, and shows in other PDF apps

FILL AND SIGN
• Fill in forms, with dates and sums worked out for you
• Draw your signature, type it, or take it from a photo of paper
• Make a form final before you send it

EDIT
• Tap a line and type. Paragraphs flow on, lists and tables keep their edges
• Swap, move, resize and turn pictures
• Even the words in a scan

REDACT FOR REAL
• Finds phone, card and ID numbers, addresses and dates of birth for you
• What you black out is deleted from the file, not just covered up

SCAN
• Turn paper into a clean PDF
• Words are recognized on your device, so scans can be searched and copied

PAGES AND TOOLS
• Reorder, turn, crop, add, take out and split pages
• Combine files, make a smaller copy, add page numbers or a watermark
• Lock with a password, remove hidden details, save pages as pictures

PRIVATE BY DESIGN
• Your documents stay on your device until you send them somewhere
• Everything works without the internet, and without an account
• The code is open for anyone to read
```

### Other languages

[`store/translations.txt`](../store/translations.txt) has the name and both descriptions in Spanish, Portuguese, French,
German, Italian, Dutch, Polish, Indonesian and Turkish. The build adds the other kinds of English, and Spanish for the United
States, and puts them all into one file, `5 Translations.txt`. In the store listing, choose
**Import translations with AI**, upload the file, and compare what Google filled in with the file before saving. Change it
whenever the English text changes; the build stops if a point is missing or a text is too long. The pictures stay English.

Each text ends by saying that the app itself is in English. That line goes once the app speaks the language.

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
Paddlefish. Read, sign, edit, scan and redact PDFs, right on your own device. Next to it, a quote with marks on it.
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
