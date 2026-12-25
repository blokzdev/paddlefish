# Architecture

Flutter, one codebase, Android and Windows. PDFium does the PDF work through `pdfrx` (viewing) and direct FFI (editing).
The `linux/` folder exists only so screens can be run and tested in development.

## Shape

```
lib/
  core/      Files, folders, settings, library. No widgets.
  engine/    Everything that touches PDFium. No Flutter widgets.
  features/  One folder per feature: its screens and its state.
  ui/        Tokens, theme and shared widgets.
```

- `engine/engine.dart` is the only door to PDFium for the rest of the app.
- `features/document/session.dart` is one open document: the live PDF, undo history, saving, recovery.
- State holders are plain `ChangeNotifier`s. No state management package.

## Rules that keep edits safe

1. **The original is never touched until the user saves.** We open a private working copy.
2. **The PDF in memory is the truth.** Edits go straight into PDFium's document. What we show is read back from it.
3. **PDFium runs on one worker.** Always go through `onEngine`. Never call it from the UI isolate, and never call
   `onEngine` inside `useNativeDocumentHandle`: that suspends the worker and deadlocks.
4. **Every edit can be undone.** Marks are reversed one by one. Anything else goes through `DocumentSession.edit`, which
   keeps a copy of the file from before. If the edit fails, that copy is put back.
5. **Edits queue.** `DocumentSession` runs one at a time, in order.
6. **Saves are whole or not at all.** Write to a side file, then swap. Android can only write over a document, so there we
   keep what was in it and put that back if writing stops halfway.
7. **What fails leaves nothing behind.** Files are as large as documents, and a full disk is a common reason to fail. The
   engine removes what a job didn't finish; whoever else makes a file calls `dropFile`. `Folders.sweep` clears up after
   runs that the system ended.

## Coordinates

"Page space" everywhere outside the engine: points, origin at the bottom left of the visible page box, before page
rotation. The engine converts to raw PDF space at its edge with `PageOrigin`. Content that must read upright on a turned
page carries `turns`.

## The viewer

`ViewerModel` holds the open document's view and hands two jobs on:

- `PageMoves` is the only thing that moves the view: going to a page or place, stepping, zooming, and the way back. A
  `Place` is a page, a spot on it and a zoom, so the same spot is found again after a restart or in another layout.
- `SearchModel` finds words. It looks past line breaks, hyphens and kinds of quote marks, and paints the matches.

"One page" and "Two pages" turn like photos: sideways by finger, up and down by wheel. `SpreadLayout` keeps each pair in the
middle of its slot, and a page that has no partner too.

`BarRoom` says what the bar above the pages shows. Save, Undo and More never change places while someone works, and what
doesn't fit moves into the menu.

PDFium's dark pages leave marks and form fields in daylight colors. `NightDocument` stands in front of the open document for
the viewer only: it draws a page with and without them, and turns just the difference. Photos put on a page stay as they are.

While scrolling, `ColumnLayout` shrinks pages that are wider than most, so one map doesn't make the letters tiny.

`reflow.dart` turns a page's letters into headings and paragraphs for the reader view. It finds columns by the gaps
between lines, so it needs no tags in the file.

## Marks

Stored as standard PDF annotations, so other apps can show and edit them. What the standard can't hold (exact width, font,
arrow heads) sits in a private `PaddlefishData` string beside it. We draw our own appearance for most types; PDFium draws
highlights and underlines. Text is drawn as outlines, so it looks the same everywhere and needs no embedded font.

PDFium will not report a mark's colour once it has a drawn appearance, so ours is kept in `PaddlefishData` too.

A mark made by another app keeps the look that app gave it for as long as only its comment changes. Moving or restyling it
draws it anew in our style.

`MarkupModel` holds the tool in hand, the mark that is picked and the one being drawn or typed. While a tool is in hand,
`PageTouch` lies over the pages and takes one finger; two fingers, the wheel and the touchpad are passed on to the viewer.
Anything drawn shows at once as a draft, which goes when the page has caught up. Steps that belong together (one swipe of
the eraser, a run of arrow keys) are one undo.

Whoever works on something on the page mixes in `AboveDock`, which measures the real dock and holds up `Lift` so that the
dock and the keyboard never hide it.

## Forms

PDFium's own form filler types into fields, so the author's fonts, formats and linked copies behave. `fillFields` opens
every page where a changed field shows, since PDFium only redraws the copies it can see.

`FieldRules` recognizes what a field's scripts expect (a date and its pattern, a number, a sum) without running them, and
the session works out the sums. `PrintedLabels` finds a field's name on the page when the form gives none worth showing.
`FillModel` groups fields into one stop per question and counts what is left. A signature is an ordinary mark, also when
it stands in a field, and `field_shade.dart` keeps the field from hiding it.

## Pages and passwords

`arrangePages` does all reordering, joining and extracting, from file to file: copied pages lean on the document they came
from until the result is saved, so every source stays open until then. The session then swaps in the result. Never subset
fonts on such a save; PDFium trims letters that copied pages still need.

Pages keep their identity where they can, so links survive. `chapters.dart` then mends the outline: a chapter whose first
page went leads to the next one it still has, and `tidy.dart` takes out the answers and descriptions that belonged to pages
that are gone. Form fields on *copied* pages become plain content, looking as they did in the app (`flattenPages`).

A crop is only a smaller window on the page. `cropPages` counts from the whole page every time, so it can be widened again.

`printFile` puts page numbers and watermarks on as outlines, each in a drawing of its own that carries a `/PfKind` note.
Printing again drops the old ones first. It never touches the page's own instructions.

Everything that makes new files ends in `_handOver` (`exports.dart`): save them, all to one folder if there are several, or
share them. PDFs saved this way join the library.

PDFium writes every object out in full and can't lock a file, so `finish.dart` goes over what it saved: it packs small
objects together if the file came that way (`isTight`) or is ours, takes out a second copy of a form that would show other
answers (`keepOneForm`), and encrypts it if asked to (AES-256, revision 6). The
live document keeps the lock it was opened with; a new password is applied to everything the session writes.

## Redacting

`redactFile` works file to file and refuses to finish unless the result is clean:

1. Marks, links and form fields under a box are removed whole (PDFium). A box that only grazes a link or a field leaves it
   alone, and where a field goes, all of it turns black, and its answer goes from everywhere else it shows (`tidyFields`).
   A comment takes the window that opens beside it and its replies along (`takeOff`), as both point back at it.
   Comments that name someone can go without what is below them. The viewer shows beforehand which fields go
   (`RedactModel.caught`), by the same rule (`isOn`).
   On a scan, a box over words grows to where their ink is (`LetterCover`), as the words behind a scan are often only
   roughly in place. Where there is no ink below, the report asks to look at that page.
2. `cutter.dart` takes covered letters, outlines and image pixels out of the page's own instructions, including drawings
   nested in it. PDFium says where every letter is; it never writes the page. Holes are bridged with a pen movement, so
   every other letter stays where it was. Letters hidden beneath others turn up on the next pass, so it repeats until
   none are left.
3. The same is done to whatever lies beyond the visible edges of any page, and the page then becomes as small as it looks.
4. Each page is drawn before and after and compared outside the boxes. If anything moved, or something could not be cut,
   the page becomes a picture with the boxes painted in.
5. Originals nothing draws any more are dropped. Pages often share one list of pictures, which would keep them alive.
6. `scrub.dart` removes the author, dates, XMP, thumbnails, attachments, scripts and spoken descriptions, and blanks
   chapters and the names of fields and links that repeat what was covered.
7. The finished file is opened again. A single letter under a box fails the whole thing. What was covered, and either name
   of a person, is looked for on all other pages and reported.

Boxes that are only marked live in `RedactModel`, not in the document. Saving, sharing, printing or leaving with some
still waiting asks first, so nobody sends a file believing they are gone. The boxes' own undo is keyed by
`DocumentSession.position`, so it runs in step with the document's: undoing a redaction brings its boxes back. Saving seals
redactions: the session drops every undo step from before them.

`plain_pdf.dart` reads the regular files PDFium saves, for the few things PDFium can't do. It is not a general parser, so
always save through PDFium before using it.

## Pictures

`preparePictures` makes JPEGs and PNGs of whatever people pick, upright and no larger than needed. The device reads them
first (`dart:ui`), then `package:image`, and `tiff.dart` unpacks TIFFs. A JPEG that is fine goes in untouched, and
screenshots and black and white pages stay PNGs, as a JPEG would smudge them.

## Editing the page

`readParts` finds the text and pictures on a page and groups letters into lines and paragraphs. `editPage` works file to
file, like redacting:

1. `page_code.dart` reads the page's own instructions and pairs them with what PDFium sees, letter by letter. If the two
   can't be matched beyond doubt, the edit is refused.
2. Old letters are struck out. New ones are written in the same font when it has them (`page_fonts.dart`), and only words
   from the change onward are laid out again, so untouched lines keep their exact places.
3. The page is drawn before and after, and compared everywhere but where the edit was. Any other difference refuses it.

Text we write carries a `/PfText` note with its line breaks and alignment, so it is still one block the next time.

A paragraph that grows takes everything below it in its column along (`makeRoom`), up to the next thing that is in the way.

On screen, `EditModel` holds what is picked or being typed; blocks are always read fresh from the document. What is picked
is known by identity (`EditPart`), so after an edit it is looked up again by where the edit put it. `PartFrames` draws
frames and takes drags, `TypeOver` is the text field on the page, and `BlockLayout` fits our fonts to the document's so that
lines break in the same places. `inReadingOrder` decides where Tab goes. After an edit
the viewer opens the new file underneath a picture of the old view (`ViewerModel.veil`), which lifts once the new pages
have been drawn, so nothing flashes.

## Scans

`looksScanned` picks the pages that are only pictures of text. `drawForReading` draws one in gray at 300 dpi, a
`TextReader` returns the words with their corners, and `addReadings` puts them behind the page as unseen text, line by
line, stretched to sit exactly over the picture. Words that overlap real text are left out, and every page must look the
same afterwards. `scan_reader.dart` tries the other ways up when a reading makes little sense, and the page is then
turned upright.

`PageReader` does this for one page as soon as its words are needed: when it is edited or redacted, or when the
highlighter is in hand. The session swaps the document quietly (`_quietly`): no undo step, nothing to save. Scans that came
with words are checked in passing. `hasSlipped` finds pages where these lie beside the ink, and `settleScans` puts them
under it. `redactFile` makes a picture of a page where that didn't work.

`takeApart` (`word_gaps.dart`) splits words that the reader ran together, where the picture has a gap between two letters
like the ones between the words around it.

Paper comes in two ways. `scanPaper` opens Google's scanner. Where there is none (`NoScanner`), and for photos that
exist already, `PaperPage` collects photos in a `PaperDraft`, which keeps each `Sheet` with its order, corners and
turns: `PaperFinder` finds the corners of the sheet, `flatten` lays what is between them flat and makes its paper white,
and `CornersPage` lets people move them. The finder asks a small network (`assets/paper/corners.net`, run by `net.dart`
in plain Dart) for places that look like corners, twice, and picks the shape whose sides are there in the photo. Only a
sure one is used without asking. Both ways end in `makeScan`, which reads the pages, names the PDF after its title and
opens it. Until then the pages lie in a folder of ours (`scans/`, and `photos/` with a folder for each draft), and the
first screen offers what a closed app has left there.

Words in a scan are changed in the picture itself. `scan_ink.dart` works out how a line looks and where the ink of each
word is, `scan_layout.dart` where the words go, and `scan_sheet.dart` takes them off the paper, moves them and draws the
new ones. The unseen text is then written anew for those lines.

## Platform code

`app.paddlefish/files` handles files on both platforms, and `app.paddlefish/reader` reads the words in one gray picture. Android: system pickers, "Open with", share sheet, printing.
Windows: file drop and the print dialog; pages are drawn to the printer by `engine/windows_print.dart`.
Both print a copy in which answers and marks are part of the page (`DocumentSession.printout`), as neither draws fields.

Android removes the internet permission in its manifest, including any a library adds.

Android also takes out the parts of ML Kit that report usage. The Windows reader works on a thread of its own and hands
its answer over through a window message, because channels may only be answered on the window's thread.

## Languages
`lib/l10n/app_en.arb` has every word the app says. Each other language is a file beside it. `flutter pub get` turns them into
`lib/l10n/gen/`, which isn't committed. Code says `l10n.save` from anywhere, also in the engine and in isolates: which
language that is was set once, by `speak()` in `l10n.dart`. When it changes, `app.dart` rebuilds everything, so words must
be asked for when they are shown, never kept in a `const`, a `final` or a setting.

- The system's language decides, or the one picked in Settings. `localeFor` keeps the region, since it decides about dates,
  numbers, inches and the order of day and month.
- `app_es.arb` is Spanish for Latin America. `app_es_ES.arb` has only what Spain says differently.
- Kotlin and C++ report problems by name. `SystemProblem` in `files.dart` has the words.
- What is written into documents, such as names of files, is in the language of the app. What is kept in settings is not.
- `lib/features/redact/local_patterns.dart` knows addresses, days and numbers of the countries, `lib/core/months.dart` the months
  and `lib/core/letters.dart` which letters count as the same when people search. All of them always apply: a document can
  be in another language than the app.
- The privacy policy and the terms are in English.
- Android's name in the "Open with" list is in `res/values-*/strings.xml`, its list of languages in `res/xml/locales.xml`, and
  the installer speaks through `tool/windows/languages.iss`.

`test/l10n_test.dart` finds words that a language lacks. `test/screens/languages_test.dart` opens every main screen in every
language on a narrow phone and fails if words don't fit. One language: `LANGUAGE=de flutter test …`.

## The website

`site/` is www.paddlefish.app: Astro makes plain files of it and Vercel serves them. It shares instead of copying: the
privacy policy, the terms and the list of changes come from `docs/`, the version and its files from the newest release
on GitHub, the pictures from the real app (`tool/site/pictures.sh`, and then `tool/site/card.js` for the picture that
shows with links). Its colors, letters and icons are the app's.

The first page has things to use, and `src/play` has a small script for each, under 30 KB in all and without a library.
`try.ts` is the document: pages of words, a list of earlier states to undo, and tools that change them. Redacting replaces
the words and throws the earlier states away, as the app does. Scrolling effects are CSS where the browser can do it, and
without scripts every page is there to read.

`show.ts` plays scenes on that document. A scene is a list of steps with a length, run by one clock, so that it can be
paused anywhere, and jumps to its end where no motion is wanted. It presses the real buttons and drags with the same
function as a visitor's finger, so a scene can't show what the document doesn't do. While it plays, the phone's insides
are `inert` and one button lies over all of them: "Try it yourself".

The river (`River.astro`) is at the top of the first page and at the foot of every page. `wave.ts` says how high the water
is at any place. The build draws the still river with it, and `river.ts` the moving one, so that both are the same and the
boat knows what it floats on. It draws only while the river is near and something moves.

Light and dark are one property, `color-scheme`, and every colour is a `light-dark()`. A choice sits in `data-sky` on the
page and in `localStorage`. `public/sky.js` puts it back before the first paint, `sky.ts` does the rest.

`site/vercel.json` forbids everything a page doesn't need: scripts and pictures from elsewhere, requests by a script to
anyone, sending a form, being put into a frame. `npm test` serves the pages under the same rules and opens each of them,
wide and light as well as narrow and dark. `play.js` plays every scene and uses everything on the first page.

## Tests

`integration_test/` runs on a real Android and a real Windows in CI, because the text readers are part of the system.

`flutter test` runs against the real PDFium. `test/fixtures` is built by `tool/make_fixtures.py`. Engine tests write what
they draw to `build/shots/engine/` so a person can look at it.

`test/screens` drives the whole app, in real time, through `Stage`. Only the system's file dialogs are stood in for.
`tool/shots.sh` runs the same tests and saves a picture of each screen to `build/shots/`.

`tool/smoke/` starts the release builds on Android and Windows in CI, opens a document, and prints how long that took and
what it uses. The pictures are among the run's artifacts.

`tool/try/try.sh` runs the real app without a screen, as a phone, tablet or desktop, and taps, types and takes pictures.
Tester agents use it, with `tool/try/TESTERS.md` as their brief. The system's dialogs, camera and text reader are stood
in for.

`CORPUS=<folder> flutter test test/corpus_test.dart` rewrites text and pictures in every PDF in a folder without changing
them, prints on the pages and takes that off again, and picks out pages. It reports each page that comes out different.
Run it after touching the engine. `test/corpus_app_test.dart` opens the same folder in the app and visits every mode, view
and tool with each document; `WIDE=1` does it on a desktop.

`tool/store/scenes_test.dart` and `play_test.dart` set the scenes for the stores' pictures, `render.js` puts words around those
for phones, and `kit.py` packs what Google Play asks for (`docs/STORE.md`).
