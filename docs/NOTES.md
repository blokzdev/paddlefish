# Notes

What took long to find out, so that nobody has to find it out twice. Design and decisions live in the other files; this
one is for quirks. Add a line whenever something costs more than a few minutes. Take a line out once it stops being true.

## Flutter and Dart

- Material comes from its own package: `import 'package:material_ui/material_ui.dart'`, not `flutter/material.dart`.
- `pdfrx` and our engine both have a `PdfPoint` and a `PdfRect`. Import pdfrx with `hide PdfPoint, PdfRect`.
- `PdfRect` is `(left, top, right, bottom)` with the origin at the bottom left, so `top > bottom`.
- After an `await`, a context may be gone because its widget was replaced, not because the screen was left. A menu or
  sheet that changes what is picked should be opened from `viewer.desk.currentContext`.
- `final a = x, (b, c) = y;` isn't Dart. A pattern needs a `final` of its own.
- Changing a `ValueNotifier` in `dispose` fails while the tree is locked. Do it in a post-frame callback.
- A closure given to `Isolate.run` inside a `State` takes the whole widget along and fails to be sent. Give a top-level
  function what it needs.

## pdfrx

- It keeps the view inside the pages plus `boundaryMargin`, which is measured on the page, not the screen. Setting
  `controller.value` can't go past that.
- Anything laid over the pages swallows the wheel and the touchpad. Pass them on with `handlePointerSignalEvent` and
  `handlePointerPanZoomEvent`, as `PageTouch` does.
- `loadStructuredText` gives one fragment per word, not per line, with the spaces in between as fragments of their own.
- It takes the keyboard focus with every tap and drag. A field that people go on typing in needs `TakesFocus(keeps: true)`.
- It waits out a double tap before it reports a tap. By then a held Shift may be up, so remember it when the pointer goes down.
- An area laid over the pages that only lets taps through (`translucent`) makes those wait too. `PickGrab` takes them itself.
- `normalizeMatrix` sees every change to the view and replaces the built-in limits, so it must do the limiting too.
- `spreadSlots` end halfway to the neighbors, so next to a narrower page their middle isn't the middle of the pages. Aim for
  `spreadBounds`.
- A layout may show each page at its own scale. Whatever lies over the pages is told the scaled size.
- `loadOutline` never ends when a file's outline goes in circles, and real files have those. Use `engine.readChapters`.
- A new `PdfDocumentRefKey` reloads everything. Change it only when the file behind it is new.
- It draws every page at 200 dpi, whatever the screen shows, and keeps up to 100 MB of that. Drawing pages just as large
  as the screen needs (`getPageRenderingScale`) saves about 50 MB, but the letters come out visibly softer. Not worth it.
- It breaks on a page so small that filling the view takes more than `maxScale`. `_closest` in the viewer keeps ahead.
- To screen readers it gives a page line by line, and its links without a name. `SpokenLayer` says it better, so what it
  says itself is left out (`ExcludeSemantics` around it).
- With a key handler of its own it is an invisible stop for Tab. The app handles all keys, and switches that off.
- A stand-in for a page has to extend `PdfPage` and implement `PdfPageSearchTextSource`, `PdfPageCancelableTextSource` and
  `PdfPageStructTreeSource`. The package's own (`PdfPageProxy`, `PdfPageRotated`) are not exported.

## PDFium

- It won't tell a mark's color once the mark has a drawn appearance, and setting a color on such a mark fails.
- Links are annotations too: mark number 0 on a page is often a link.
- It can't link one mark to another or write encryption.
- Its page writer drops gradients, soft masks and Type 3 text. Never let it write a page that already has content.
- Even a page it wrote itself loses things the second time: it drops transparency and fonts it thinks are unused. That is
  why page numbers go in through `PlainPdf`.
- Setting a far too large crop box and loading the page again gives the whole sheet, also when a page inherits its size.
- `PlainPdf` reads only what PDFium wrote. Save through the engine first, in tests too.
- It redraws the copies of a form field only on pages that are open. Open every page that shows one while filling it in.
- It won't fill a read-only field or let go of a chosen round button. Take the flag off, make the change, put it back.
- It draws form fields after all other annotations, so a field with a background hides any mark on it.
- Its dark mode recolors what belongs to the page itself. Marks and form fields keep their colors: a signature vanishes, and
  a highlight lights up. `NightDocument` puts that right.
- A form's fields are drawn twice over: by the form filler from the answer, which is what the app shows, and from the look
  stored in the file, which is what flattening uses. Programs that fill in forms often leave the stored one old or empty.
  `flattenPages` has the form filler renew it first.
- `FPDFPage_Flatten` says it worked on a page whose list of marks is empty or holds only links. Nothing is added then.
- An answer may stand on a field above its boxes, so that one answer shows in several places. Taking a box off its page, or
  the page out, leaves the answer in the file. The tags for screen readers keep what they said of a page too. `tidy.dart`
  goes through both, in the finished file.
- A comment made in Acrobat has a window of its own (`/Popup`) and replies (`/IRT`), which point back at it. Taken off the
  page, it stayed in the file through them, words and all. `takeOff` is the one way to remove a mark.
- Official forms often come twice in one file, the second time as `/XFA`, which only Acrobat reads and prefers. What was
  filled in here didn't show there. `keepOneForm` takes the second copy out when saving.
- `FPDFAnnot_SetAP` makes a new drawing whose corner is the page's, while a field's own drawing starts at the field's.

## Flutter

- `CallbackShortcuts` runs every binding that fits a key. `SingleActivator`s don't compare equal, so a second one for the
  same key doesn't replace the first.
- Widgets come from `material_ui`, but `flutter_test` knows only the framework's own. `find.byTooltip` misses a tip with
  `excludeFromSemantics`; `Stage.tip` finds it.
- A drag starts only after 18 pixels for a finger. `MediaQuery.gestureSettings` changes that for what is below it.
- `onPanCancel` also fires after every plain tap. An accepted drag always ends with `onPanEnd`.
- Where a cursor is on the screen goes stale as soon as the page moves. Ask the `RenderEditable` each time.
- Fields laid over a page take on the phone's text size. `ViewerCanvas` switches that off for all of its layers.
- A text field that isn't in a scroll view can't bring its cursor into sight. `FollowsCaret` reports it instead.
- What is picked is kept clear of the dock while that still changes its height: a hint above it goes, options open. So the
  pages are lifted first, which can be taken back, and that turns into scrolling only once everything rests (`Lift`).
  Scrolling at once goes too far, and the second tap of a double tap lands on something else.
- `find.semantics.byLabel` finds several nodes. `isSemantics` wants one of them: `.evaluate().single`.
- Never let a widget come and go around a whole screen (`isNight ? Theme(child: x) : x`). Everything below is built anew:
  positions are lost, and the tree for screen readers trips over keys that moved ("identical(childRenderObject,
  parentRenderObject)"). Always wrap, and change what is passed in.
- A message that was said on a page may outlive it, and its `ScaffoldMessenger` too. Ask `mounted` before touching it.

- Moving words out of the code by a script also moves patterns and names of PDF fields ("AFNumber", "[A-Za-z]"). They look
  like texts, and tests in English still pass.
- Closures given to `Isolate.run` inside of a `State` drag the whole screen along and fail. Use functions outside of classes.
- `intl` knows the days of a language only after `GlobalMaterialLocalizations` was loaded for it.
- "i".toUpperCase() is wrong in Turkish, and "İ".toLowerCase() has two characters. `inCapitals` and `plainLetters` know.

## Test documents

- `tool/make_fixtures.py` rewrites every fixture, and not to the same bytes. Keep the one you meant to change and
  `git restore` the rest. The step for `secrets.pdf` needs fontTools.
- Letters come out wrong in one line of an old form? Look for `CID TrueType`, `Identity-H`, not embedded, in `pdffonts`.
  Such a file names letters by their number in the author's own Arial, so no viewer without that font gets them right.

## Tests

- Screen tests run in real time: `main()` sets `LiveTestWidgetsFlutterBinding().framePolicy` to `fullyLive`, and waits are
  `stage.settle()`, never `pumpAndSettle`.
- Tests are Android unless told otherwise. For a desktop, pass `variant: TargetPlatformVariant({TargetPlatform.windows})`.
  Tips there end in a shortcut, "Undo (Ctrl Z)", so find them with `Stage.tip` or `stage.tapTip`.
- `stage.type` fails if no field has the keyboard. That is on purpose.
- `integration_test/` runs only in CI, on a real Android and Windows. The same rule about tips goes for Windows.
- A "would not hit test" warning about a form field is harmless: the page below takes the tap.
- `flutter test` runs in the repository, so a test that saves must work on a copy. Saving once overwrote a fixture and broke
  another test in the same file.
- Look at the pictures. `SHOTS=1 flutter test test/screens/x_test.dart` writes them to `build/shots`.

- Never run `flutter test` twice at once in one folder. Both write `build/test_cache`, and from then on the compiler eats all
  memory and "exited unexpectedly". Remove that folder to get well again.
- The whole suite takes six minutes. Run it in a copy of the project (`rsync` without `build` and `.git`), and work on.
- After a change to `pubspec.yaml` all tests build `build/unit_test_assets` first. Several runs at once in one folder get in each
  other's way there: run one small test alone, then the others.
- `find.text` on a changed scan finds nothing: its words are in the page. Ask `viewer.edit.partsOn(page)`.
- After an Android build in the same folder, every screen test fails with "ink_sparkle.frag does not contain appropriate
  runtime stage data … Found stages: Vulkan". Delete `build/unit_test_assets`.
- `ViewerModel` has a method called `print`. To trace something in it, use `debugPrint`.
- A program that a test starts has to be listened to until it ends. `process.stdout.first` stops listening after the first
  words, and the next ones end the program with "Broken pipe": here it let go of a lock, but only on a busy machine.
- Files in `test/engine` that run at the same time in one folder share the pictures in `build/shots/engine`. A picture that is
  empty or missing there is one test reading what another is still writing. Run them one after the other, or in a copy.
- A test that waits for a text to be gone passes forever once that text is worded differently. After changing words, look
  for `findsNothing` as well.

## Trying the app

- `tool/try/try.sh` runs a release build for Linux, so `defaultTargetPlatform` stays Linux even as a phone. Only
  `standInKeyboard` tells the app that a phone has no keyboard.
- `try.sh NAME wait` takes seconds.
- `try.sh NAME memory` counts what Linux's allocator holds on to, which can be 200 MB after a large scan. Start the app
  with `MALLOC_MMAP_THRESHOLD_=131072 MALLOC_TRIM_THRESHOLD_=131072` to see what it really uses. Then it stays level, over
  700 pages and 24 documents: about 320 MB for the library and 410 to 500 with a long document.
- PDFium reads a whole file into memory while it measures the pages, and keeps the version before an edit for two seconds.
  So a scan of 331 MB takes about that much to have open, and three times that at most while it is made searchable. To
  measure it, call `malloc_trim` through `dart:ffi` once those seconds are over: what stays then is really in use.
- Compare two versions of the code with a copy of the old file (`git show HEAD:file`), and check that the pictures differ.
  A `git stash` that quietly does nothing makes everything look the same.
- `xdotool` is faster than any hand. A held key needs 0.2 seconds before the click, or the app hasn't seen it yet.
- Don't rebuild it while testers are running: they share the build.
- Typing with nothing focused presses keys on the page, and a space turns the page.

## The release builds in CI

- Release builds are shrunk (R8), and tests and debug builds aren't. Since version 9, Android's build tool removes the
  empty constructor of a class even if a library's rule keeps that class. Google's scanner and text reader make their parts
  by name, so both failed on every phone in 1.0.1 while every check was green. `android/app/proguard-rules.pro` keeps them.
  To see what is gone: `build/app/outputs/mapping/release/usage.txt`, and `dexdump -d` on the `classes.dex` of the APK.
- An exception in a channel's handler reaches Dart as an error, without a message if it had none. Whatever that call had
  put aside stays there: a picker that failed to open was answered a second time by the next one, "Reply already submitted".
- Google's scanner puts its pictures into *our* private cache (`mlkit_docscan_ui_client`) and gives back `file://` addresses.
  A check that refuses our own private files, which is right for what other apps hand over, refuses those too. Nobody
  clears that folder but us.
- Android may close the app behind a picker, a camera or "Save a copy". The answer then reaches a new activity before Dart
  runs. `MainActivity` keeps in `onSaveInstanceState` what it was waiting for, and `launchedWith` hands over what came.
- `onNewIntent` can come before Dart runs too: when Android closed the app in the background, a PDF tapped elsewhere arrives
  that way at the new activity. Nobody listens yet, so it has to wait for `launchedWith`.
- Flutter takes the address of an opened document for a page of the app and tries to go there. `flutter_deeplinking_enabled`
  in the manifest switches that off. In a release build such an error is nothing but a line of information in the log.
- `MergeSemantics` around a card swallows the buttons in it, for screen readers as for `uiautomator`. Describe the card with
  one `Semantics`, and leave its buttons outside.
- The other way round, two things in a `Stack` or `Row` without any borders of their own are read out as one: the page
  counter and the document's name were "1 of 8, Page, report". `Semantics(container: true)` keeps a thing to itself. With a
  button that doesn't say so either, the button becomes as large as the screen: "Done" was that in every dock.
  `every_size_test.dart` looks for both on every main screen. A `Tooltip` does the same with its words: exclude those.
- An emulator that has just started may be so busy that its own home screen hangs. "Pixel Launcher isn't responding" then
  lies over everything, and nothing on the screen says what the test looks for. The script closes such messages.
- `uiautomator` finds the heading of a dialog before the button of the same name. Prefer what is `clickable`, and look at
  `enabled`: a button that can't be pressed is on the screen as well.
- The Play Store may update Google Play services while its scanner is open. Android then closes the scanner, which looks like
  someone backing out (`stop com.google.android.gms due to installPackageLI` in the log). Trying again is all there is to do.
- When Google Play services updates itself, Android 17 starts every app afresh that had one of its windows open, such as
  the scanner. In the log that is `PackageUpdateActivity`.
- What Google Play sends is not an APK of ours but parts of the bundle. CI cuts it up in the same way, and Android 16 gets
  those. Gradle can only do it right after `flutter build appbundle`: `flutter test` leaves its own list of plugins behind.
- `share_plus` names a file for the other app after its path, on Android and Windows, whatever names it is given. So files
  are copied under their own names first. A name can have 255 *bytes*, which in Hindi is 85 letters.
- Java's words for a failure of our own code reach Dart as `PlatformException(error, …)`. They are for the log, not for
  people: `FileAccessException.from`.
- Up to Android 9 the system's own list of files (`content://media/external/file/36`) has no `_display_name` for a PDF, only
  `_data`, the place where it lies. Up to Android 10 the file picker leaves out the device's own storage, and what it calls
  Downloads holds only what came from the internet. `EXTRA_SHOW_ADVANCED` changes that. It is hidden in the SDK, and was
  called something else before Android 10, so both names are given. The picker's source says so (`Shared.java`).
- `uiautomator dump` waits until nothing moves, so on a busy test device a message of ours can be gone before the screen
  has been read. Look for it right after the tap that causes it, with nothing in between that may have to wait.
- On Android 7 `uiautomator` gives what a Flutter button does with an empty line before it.
- Not every touch says that it is a finger's. Those of Voice Access, Switch Access and the like come as `TOOL_TYPE_UNKNOWN`,
  on Android 15 too, and so do those of `adb shell input` up to Android 11. Flutter's `supportedDevices` leaves them out,
  so holding a word did nothing. `Touch.kt` makes them a finger's before Flutter gets them. The file picker of Android 7
  ignores them as well, which looks as if a tap had missed. `adb emu event mouse X Y 0 1`, and then `0 0`, comes from the
  emulator's glass and counts as a finger everywhere.
- Google's scanner can be tested without paper: its "Import from gallery" takes a photo and finds the page in it.
  `tool/smoke/android.py` goes that way with `test/fixtures/paper.jpg`, a letter that lies askew on a table. The emulator
  runs with `-camera-back none` for that: whatever its pretend cameras show, the scanner takes for a page after two seconds.
- Emulators without the Play Store have no scanner of Google's, so there the test takes photos with the camera app. That one
  needs `-camera-back emulated`, and asks its own questions the first time.
- Google's scanner says `UNSUPPORTED` on devices with less than 1.7 GB of memory, and that is for good. Anything else may
  pass: it is fetched at the first call, which takes seconds to minutes. Asked again while it is being put together, it opens
  and says "Something went wrong. Try again later" by itself. The next try works.
- An emulator may drop its connection once more right after it says that it has started ("device offline"), Android 17's
  more often than not. Whatever was being asked is lost with it, without an error that stands out. If it is the install,
  nothing works after that, and the pictures show an empty home screen: `tool/smoke/android.py` repeats it until it says
  "Success". If it is the first key press of the action that starts the emulator, that ends with exit code 255 before the
  script has begun: `androids` starts it a second time then, and only then.
- Android 7's emulator stops for good while starting if it has 4 GB of memory, without a word: every `adb shell` just hangs,
  and the emulator action waits for it until the job's time is up. With 2 GB it starts in a minute. (Found by starting it
  in six ways at once in a workflow of its own, which takes two minutes. Do that sooner.)
- `uiautomator dump` works on Flutter: asking for it switches on the descriptions for screen readers, which are then in
  `content-desc`. That is how `tool/smoke/android.py` presses buttons in a release build.
- `tool/smoke/` prints its figures in the logs of `on-android` and `windows`. In December 2026: Android starts in 1.0 to
  1.6 s and uses 73 MB, 86 with a document; Windows starts in 0.7 s and uses about 190 MB.
- Look at the pictures too (`pictures-android`, `pictures-windows`). The Windows machine has a screen of 1024 × 768, and
  that is how we saw that our window was larger than a small laptop's screen. The script checks that now.
- An emulator can hang while it starts (a load above 100, minutes later still). Nothing of ours has run by then. The script
  starts it once more, and only then: whatever goes wrong afterwards is a reason to look.
- **"429 Too Many Requests" from Maven Central** for something of `io.flutter`: Gradle asks every server in turn, and Flutter's
  files are only on Flutter's. "Not here" lets it go on, "too many requests" ends the build. `android/build.gradle.kts`
  asks only Flutter's server for them. To see who is asked: `./gradlew -q :app:dependencies --configuration
  debugRuntimeClasspath --refresh-dependencies --info | grep io/flutter`.

## Windows

- A new Windows lacks the Visual C++ runtime, and then a Flutter app doesn't even start. CI's machine has it, so nothing
  showed. `windows/CMakeLists.txt` now ships it, and `tool/smoke/windows.ps1` looks at which copy is in use.

- Every double click opens a window that is a run of its own. All of them share the app's folder, so whatever is kept in
  memory and written whole undoes what another window wrote. `Library` reads its list again before each change, under a
  lock, and unsaved work is only offered once its window is gone (`Folders.isOpen`).
- The box for saving doesn't add ".pdf" to a name such as "Report v1.2", and hasn't asked about the file we then write.
- `msvcp_win.dll` looks like the runtime but belongs to Windows.
- The installer runs on Linux under Wine, which shows a change in seconds. `apt-get install wine wine32:i386`, then Inno
  Setup, which is inside its Chocolatey package. Start Wine with `env -i` and only `HOME`, `PATH`, `DISPLAY` and
  `WINEPREFIX`: with this machine's own variables it crashes at once.
- Look at the installer in the dark too. Leaving its pictures empty isn't enough there: without `WizardImageFileDynamicDark=`
  and `WizardSmallImageFileDynamicDark=`, Inno Setup puts its own box over our words.
- Inno Setup moves the finishing page's text and checkboxes just before showing them, so they are placed in
  `CurPageChanged`.
- Wine isn't enough to judge the installer. The page for an open Paddlefish never came up there, and only the pictures of
  `pictures-windows` (`setup-*.png`) showed a red sign and a button "Back" on it, and a strip of river behind a checkbox.

## The website

- `astro check` must run before `astro build` to find mistakes in the pages; the build alone doesn't look for them.
- GitHub-style Markdown turns a bare `www.` address into a link with `http://`. Write the whole address or none.
- A page whose rules forbid inline scripts can still hold JSON-LD: that is data, not a script.
- Those rules also drop `style="…"` in the markup, without an error in the build. Use a class. A script may set `el.style`.
- Astro keeps the styles of a part to itself, but not the names in `is:global` styles and in `querySelector`. A second
  `.fold` or `.text` somewhere else on the page is found too. Search below the part's own element.
- Holes in a tilted sheet: one white layer with `mask-composite: exclude`. Rows with gaps between them show their seams.
- An element whose `visibility` fades in can't take the focus in the first frame. Let only the way out fade.
- A deep `rootMargin` leaves things waiting that are plainly in view: with 35% at the bottom, a section stayed blank for
  anyone who stopped scrolling early.
- The CSS property `scale` also stretches a `translate()` inside `transform`, because `transform` comes last. The finger
  landed beside every button. Place such a thing with the property `translate`.
- `inert` keeps people and the keyboard out, but a script's `.click()` still works. That is how the show presses buttons.
- After `cancelAnimationFrame` nothing more is drawn. Setting a flag alone still lets one frame through.
- The time a frame is told can lie before the end of the last frame, when the device is busy. A clock that takes
  `performance.now()` in between runs slowly or backwards. Count from frame to frame, and never less than 0. `check.js`
  tells every frame that plays a time that is 30 ms late.
- axe wants every visible word inside a button in its name, also those that are `aria-hidden`. Lay an empty button over it.
- `Input.synthesizeScrollGesture` scrolls nothing in a headless browser. Touches sent one by one with
  `Input.dispatchTouchEvent` do scroll, by themselves and with scroll snapping.
- A rule for "reduce motion" with `transition-duration: .01ms` on everything gives every property a transition. Whoever
  changes a class and measures right away gets the old places. With `0s` there is none.
- Scroll snapping also moves things when the page has just loaded. Turn it on when somebody slides.
- Links without underlines: axe (`link-in-text-block`) accepts another weight instead of 3:1 contrast to the text around it.
  It doesn't notice bold words next to the link, which look the same to someone who can't tell the colors apart.
- Two layers of a wave that end on the same edge leave a faint line of the lower one. End the lower one a little earlier.
- axe doesn't see that `overflow: hidden` cuts something off, and measures the words below against it. `auto` it knows.
- A CSS scroll animation counted from the top of the page (`scroll()`, 0 to 110vh) is over before a phone gets to what it
  moves, because there everything sits one below the other. Count from where the thing itself is.
- An `IntersectionObserver` whose margins leave a strip of no height (40px and 99%) sees nothing on a low screen, without
  an error.
- Strokes drawn by a finger go far outside a small box. Fit them (`getBBox`), and catch the next stroke above and below the
  line too, or it scrolls the page.
- `<picture media>` and `<meta media>` only know what the system wants. When the page has its own light and dark, a script
  has to change their `media` too (`sky.ts`).
- Run `site/check.js` by itself. With a second one or other browser work next to it, the home page takes longer than the 16
  seconds the check allows for the phone to finish a scene, and it says "can't be used".
- During a view transition an element with its own `view-transition-name` changes at once instead of with the circle.
  Take its name away for that moment, with a rule stronger than Astro's scoped one.
- A script without `import` or `export` shares its names with all others for the type checker. `moduleDetection: force`.
- Guard scroll effects with `@supports (animation-timeline: view())` and `prefers-reduced-motion`, or it stays unfinished.
- Other browsers: `apt-get install webkit2gtk-driver xvfb` gives Safari's engine and a WebDriver for it. Firefox from
  mozilla.org can be driven by `puppeteer-core`. A word clicked in the document is drawn anew, so look it up again.
  Leave WebKit's drawing alone: with `WEBKIT_DISABLE_COMPOSITING_MODE` or `WEBKIT_DISABLE_DMABUF_RENDERER` it has no
  perspective, and tilted things are in other places than in Safari. `matchMedia('(-webkit-transform-3d)')` tells.
- Preloading the fonts delays the first view on a slow phone (by 40 to 180 ms, measured twice) and gains nothing one could
  see. Measure with HTTP/2 and compression, as Vercel serves it: a plain local server shows jumps that aren't there.
- The first build makes some 150 pictures and takes a minute. Later ones take seconds, thanks to `node_modules/.astro`.
- In `vercel.json`, `/:path*` matches every address except the bare `/`, also in Vercel's own example. Use `/(.*)` and `$1`.
- Vercel, behind Cloudflare: the records there have to be "DNS only". With the orange cloud the site redirects forever.
- Vercel builds this repository although it uses SHA-256, and a first build logs `fatal: bad revision ''`: that is the rule in
  `vercel.json` finding nothing to compare with, and it goes on to build.
- Claude's connection to Vercel may read projects, domains and build logs, but not create a project (403). The owner did.
- Lighthouse and PageSpeed Insights call `robots.txt` invalid and give 92 for search. They fetch it from inside the page,
  which our rules forbid (`connect-src`). A false alarm: search engines fetch it themselves. Don't loosen the rules for it.
- A Lighthouse run without any times (`NO_NAVSTART`) is a slip of the tool. Run it again.
- A colon followed by a blank in the head of a guide breaks the build. Reword it or put the line in quotes.
- `acrobat-alternative.astro` names Adobe's prices and plans with a date. Read Adobe's pages again now and then.

## Real files

- Real files find what fixtures don't. The source packages of pypdf, pikepdf and PyMuPDF carry hundreds of odd PDFs in
  their tests. `CORPUS=<folder> flutter test test/corpus_test.dart` runs over them; `pdftoppm` gives a second opinion. Pick
  one pass with `--plain-name redacts`, and set `SHOTS=<folder>` to see pages that came out different.
- A Type 3 font may claim that every letter is as tall as the page (`test_3362.pdf` of PyMuPDF). Boxes around its words are
  then far too big. They cover too much, never too little.
- `DIFFERS` in the `rewrites` pass has to be looked at, one by one: the edit it tries changes nothing, so neither should
  the page. Scans and bitmap fonts may land a fraction of a pixel elsewhere, which nobody can see. Letters that moved are
  a bug.
- What can be seen of a line ends before its last letter does: every letter has a blank edge, wide for a "1". Compare ink
  with ink and widths with widths, or lines look as if they didn't fit by a point or two.
- Scanners write their hidden text in odd ways: a space of its own after each word, a word in two pieces, lines that run
  past the paper, and (an Epson, `indirect-rotation.pdf` of PyMuPDF) up to three quarters of the words beside their ink.
  `hasSlipped` counts how many lie on bare paper: 19% or more there, at most 3% in every other file.
- The words behind a scan are where the program that read it guessed. Boxes around them left tops of letters, or a whole last
  digit, in sight. `LetterCover` follows the ink: letters of one word stand closer than 14 % of its height, and a thin 1 is
  only told apart from the next word by how wide the word should be. Whether words run up the page is told by their
  letters, not by the shape of the box, which is as good as square around "12".
- PDFium's flattening takes a page at its word: it ignores a page size stated once for all pages, honors a crop larger
  than the paper, and ticks a box whose state isn't stated. `_stateSize` and `flattenPages` settle all three first.
- `FPDF_RenderPageBitmap` never draws the fields of a form, whatever flags it gets. That takes `FPDF_FFLDraw`, and Android's
  print screen didn't call it either for years. So forms were printed empty. `DocumentSession.printout` makes the answers
  part of the page first, and `fieldBoxes` says where fields are when looking for what is on a page.
- "Microsoft Print to PDF" asks for a file name inside `StartDoc`. Backing out there looks like a failure, except that
  `GetLastError` says 1223. Given a file name (`PrintJob.output`) it asks nothing, which is how `device_test.dart` prints.
- A page may end in the middle of an instruction, as in a download that was cut off. It looks fine, but swallows whatever is
  added after it, so a final copy lost its marks and signature without a word. `flattenPages` checks that they arrived.
- In a final copy, marks lie over the fields they were put on, while the open form draws fields last. That isn't a loss.
- PDFium leaves half a pointer (`/N 00 R`) where a reference led nowhere. Other readers skip it, and so does `PlainPdf`.
- `PdfPage.render` draws form fields and `FPDF_RenderPageBitmap` alone doesn't. Compare pages drawn the same way.
- The passes over a collection take one core each. `PART=0 OF=3` and so on share the work between three.
- A line may start with a star, a raised number or a blank of another size. Never take its size from its first letter.
- PDFium counts an empty signature field as a signature. Only one with a byte range has been signed.

## Pictures

- `package:image` turns a JPEG upright while decoding it and then says it is upright, so asking the decoded picture whether
  the file can go in as it is squeezes every photo stored on its side. Ask `decodeJpgExif`.
- Its pictures with one channel keep gray in red. Written as a JPEG they come out red. `convert(numChannels: 3)` first.
- Its TIFF reader makes noise of ZIP with a predictor and of 16 bits, and gives up on PackBits, on JPEG with shared tables
  and on some BMPs. `tiff.dart` unpacks TIFFs before handing them over. It reads no file whose colors are stored apart.
- `dart:ui` reads photos three times as fast with far less memory, turns them upright, and on Android 9 and up reads HEIC.
  It only works outside of an isolate, and knows no TIFF.
- Frames in tests here are coarse, so an animation takes a few big steps, on a phone many small ones. What compares one frame
  with the one before can work in tests and never on a device. `timeDilation = 8` shows it.
- The app's words also stand in `tool/smoke/android.py` (and in `site/play.js` those of the website's demo). An old one costs
  half an hour of CI. `tool/smoke/words.py` finds words that are gone; it can't tell when two screens share one.
- `PaperFinder` is measured with `tool/paper/measure.dart` on photos whose corners are known. The set is SmartDoc 2015,
  challenge 1 (CC BY 4.0, on Zenodo): videos of 30 sheets on five tables, one of them full of pens and cables. It isn't in
  the repository. Photos of a table without a sheet and photos filled by a sheet belong to it: a rule that finds more paper
  also finds more where there is none.
- Where paper fills the photo, its writing looks like a sheet. An unsure guess is dropped if the color is the same on both
  sides of one of its edges (`_goesOn`). Measured: 25 of 30 wrong guesses go, and 1 good one of 6 on difficult photos.
- The shape of a sheet can only be worked out from a photo that wasn't cropped, as the middle of the photo has to be the
  middle of what the camera saw. Test photos must not be cut out of larger ones.
- What is see-through in a picture is black in its colors. Mind `a` when looking for ink or light.
- Make test pictures with `convert`, but check them with Pillow: `convert` wrote a color page with one bit per color.
- A rule tuned on one set of photos says little about others. SmartDoc has six tables and six kinds of page: 95 % there was
  38 % on the hand-checked photos of `mapo80/DocCornerDataset` (Hugging Face, `test_reviewed`), for models too. Keep those
  485 as the exam: tune on photos of its `test` part that aren't among them.
- What helped DocAligner's network find corners, by the share of right outlines among 686 photos: 60 % as it comes, 74 %
  with a fifth of the photo as margin (repeat the outermost pixels) and each spot taken as the middle of its upper half,
  79 % with a second look from closer up and edges between the spots as the judge. Its best is about 87 %. Mirrored looks,
  a trained mixture of 17 signs and lines as further candidates brought nothing. A tenth of the "true" corners are wrong.
- A network of plain steps needs no library: `net.dart` runs 640 million multiplications in 0.15 s on one core, four times
  slower than ONNX Runtime, which would add 15 MB per processor. `Float32x4` is only fast when nothing stores it in an
  object, so gather numbers into blocks first. Mixtures with weights in registers (`shuffle`) were the biggest step.
- Moving sides to the strongest edge nearby helps by a hair and hurts further away, where the edge is print. Five dots of
  1200 is far enough.

## Names and licenses

- On Windows, `CompanyName` in `Runner.rc` is part of the path of people's lists and signatures (`path_provider`). It says
  Paddlefish, not Blokz Development Co., and has to stay that way.
- Flutter's list of licenses only knows Dart packages. PDFium, what is in it, and Android's libraries are missing from it
  without a word. `tool/licenses.py` gathers them: PDFium's from the archive that the build downloads, Google's from the
  `third_party_licenses` files inside its libraries.

## Git and GitHub

- Work on a branch, open one pull request per phase, and merge once `check`, `android`, `on-android` and `windows` pass. A
  new push cancels the run before it.
- The repository uses SHA-256, so commit ids have 64 characters. The merge call wants all of them.
- Commit messages never name a model.
- A cloud session may push its own branch only. A tag gets a 403 that shows as "the remote end hung up unexpectedly". That's
  one reason why a release starts with a button (docs/RELEASE.md).
