# Notes

What took long to find out, so that nobody has to find it out twice. Design and decisions live in the other files; this
one is for quirks. Add a line whenever something costs more than a few minutes. Take a line out once it stops being true.

## Flutter and Dart

- Material comes from its own package: `import 'package:material_ui/material_ui.dart'`, not `flutter/material.dart`.
- `pdfrx` and our engine both have a `PdfPoint` and a `PdfRect`. Import pdfrx with `hide PdfPoint, PdfRect`.
- `PdfRect` is `(left, top, right, bottom)` with the origin at the bottom left, so `top > bottom`.
- After an `await`, a context may be gone because its widget was replaced, not because the screen was left. A menu or
  sheet that changes what is picked should be opened from `viewer.desk.currentContext`.
- Changing a `ValueNotifier` in `dispose` fails while the tree is locked. Do it in a post-frame callback.

## pdfrx

- It keeps the view inside the pages plus `boundaryMargin`, which is measured on the page, not the screen. Setting
  `controller.value` can't go past that.
- Anything laid over the pages swallows the wheel and the touchpad. Pass them on with `handlePointerSignalEvent` and
  `handlePointerPanZoomEvent`, as `PageTouch` does.
- A new `PdfDocumentRefKey` reloads everything. Change it only when the file behind it is new.

## PDFium

- It won't tell a mark's color once the mark has a drawn appearance, and setting a color on such a mark fails.
- Links are annotations too: mark number 0 on a page is often a link.
- It can't link one mark to another or write encryption.
- Its page writer drops gradients, soft masks and Type 3 text. Never let it write a page that already has content.

## Tests

- Screen tests run in real time: `main()` sets `LiveTestWidgetsFlutterBinding().framePolicy` to `fullyLive`, and waits are
  `stage.settle()`, never `pumpAndSettle`.
- Tests are Android unless told otherwise. For a desktop, pass `variant: TargetPlatformVariant({TargetPlatform.windows})`.
  Tips there end in a shortcut, "Undo (Ctrl Z)", so find them with `Stage.tip` or `stage.tapTip`.
- `stage.type` fails if no field has the keyboard. That is on purpose.
- `integration_test/` runs only in CI, on a real Android and Windows. The same rule about tips goes for Windows.
- A "would not hit test" warning about a form field is harmless: the page below takes the tap.
- Look at the pictures. `SHOTS=1 flutter test test/screens/x_test.dart` writes them to `build/shots`.

## Trying the app

- `tool/try/try.sh` runs a release build for Linux, so `defaultTargetPlatform` stays Linux even as a phone.
- Don't rebuild it while testers are running: they share the build.
- Typing with nothing focused presses keys on the page, and a space turns the page.

## Git and GitHub

- Work on a branch, open one pull request per phase, and merge once `check`, `android`, `on-android` and `windows` pass. A
  new push cancels the run before it.
- The repository uses SHA-256, so commit ids have 64 characters. The merge call wants all of them.
- Commit messages never name a model.
