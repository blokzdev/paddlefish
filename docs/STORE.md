# Store listing

What to paste into Google Play and the Microsoft Store. The pictures are in `store/`; `node tool/store/render.js` makes
them again from real screens.

## Name

Paddlefish: PDF editor & sign

## Short description

Read, sign, edit, scan and redact PDFs, right on your own device.

## Description

Tap a PDF and it opens. Read it, sign it, fix a typo, or black out what nobody else should see.

Paddlefish brings what you'd expect from a big desktop program to your phone. Nothing is uploaded for it: the Android app
doesn't even have permission to go online.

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

## Details

| | |
| --- | --- |
| Category | Productivity |
| Tags | PDF, document editor, signature, scanner |
| Price | Free. No purchases inside the app, no ads. Say so only in these fields: [Google wants no such words](https://support.google.com/googleplay/android-developer/answer/13393723) in the texts and pictures |
| Privacy policy | https://www.paddlefish.app/privacy |
| Website | https://www.paddlefish.app |
| Audience | 13 and over. Nothing in it is made for children |
| Content rating | Everyone: no violence, no gambling, nothing shared between users |

## Google Play: data safety

Paddlefish itself collects and shares nothing. The scanner is Google's own (see `PRIVACY.md`), and Google asks apps to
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

## Google Play: other declarations

- No sign-in is needed to review the app.
- The app has no ads and doesn't use the advertising ID.
- It isn't a news, health, finance or government app.
- It asks for no permission to see all files. Documents come from the system's file picker or from other apps.

## First release

1. Make the signing key (`RELEASE.md`) and keep a copy of it in a second safe place.
2. Upload `app-release.aab` to a closed test. New personal developer accounts need 12 testers for 14 days first.
3. Go through a real scan, sign, edit and redact on a phone from that test.
4. Then open it to everyone, a part at a time.
