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
6. **Saves are atomic.** Write to a side file, then swap.

## Coordinates

"Page space" everywhere outside the engine: points, origin at the bottom left of the visible page box, before page
rotation. The engine converts to raw PDF space at its edge with `PageOrigin`. Content that must read upright on a turned
page carries `turns`.

## Marks

Stored as standard PDF annotations, so other apps can show and edit them. What the standard can't hold (exact width, font,
arrow heads) sits in a private `PaddlefishData` string beside it. We draw our own appearance for most types; PDFium draws
highlights and underlines. Text is drawn as outlines, so it looks the same everywhere and needs no embedded font.

PDFium will not report a mark's colour once it has a drawn appearance, so ours is kept in `PaddlefishData` too.

## Forms

PDFium's own form filler types into fields, so the author's fonts, formats and linked copies behave.

## Pages and passwords

`arrangePages` does all reordering, joining and extracting, from file to file: copied pages lean on the document they came
from until the result is saved, so every source stays open until then. The session then swaps in the result. Never subset
fonts on such a save; PDFium trims letters that copied pages still need.

Pages keep their identity where they can, so links and outlines survive. Form fields on *copied* pages become plain content.

PDFium can open locked files but not make them, so `pdf_crypt.dart` encrypts the finished file (AES-256, revision 6). The
live document keeps the lock it was opened with; a new password is applied to everything the session writes.

## Platform code

One channel, `app.paddlefish/files`, on both platforms. Android: system pickers, "Open with", share sheet, printing.
Windows: file drop and the print dialog; pages are drawn to the printer by `engine/windows_print.dart`.

Android removes the internet permission in its manifest, including any a library adds.

## Tests

`flutter test` runs against the real PDFium. `test/fixtures` is built by `tool/make_fixtures.py`. Engine tests write what
they draw to `build/shots/engine/` so a person can look at it.

`test/screens` drives the whole app, in real time, through `Stage`. Only the system's file dialogs are stood in for.
`tool/shots.sh` runs the same tests and saves a picture of each screen to `build/shots/`.
