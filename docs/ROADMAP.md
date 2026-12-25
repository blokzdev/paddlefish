# Roadmap to v1

Tick an item only when it works end to end and has been looked at on screen.

# Building

## Phase 0 – Foundation
- [x] Docs, scaffold, tokens and theme, app icon
- [x] GitHub Actions: analyze, test, Android APK, Windows build

## Phase 1 – Read
- [x] Open from picker, "Open with", share sheet, drag and drop, command line
- [x] Library: recents with covers, stars, search, remove
- [x] Viewer: smooth zoom and scroll, resume where you left off, page scrubber
- [x] Search, outline, thumbnails, bookmarks, links, text selection and copy
- [x] Layouts: scroll, single page, two pages; paper, sepia and night page colors
- [x] Reader view: reflowed text with adjustable size
- [x] Password-protected files, damaged files, clear errors
- [x] Share and print

## Phase 2 – Mark up
- [x] Highlight, underline, strike, squiggle
- [x] Pen, marker, eraser, shapes, line, arrow, text box, note, stamp, image
- [x] Select, move, resize, restyle, duplicate, delete
- [x] Undo and redo, comments list
- [x] Save, save a copy, recovery after a crash

## Phase 3 – Fill and sign
- [x] Text, checkbox, radio, dropdown, list fields; next/previous field
- [x] Signatures and initials: draw, type, image; saved on device
- [x] Date, tick, cross, dot; flatten

## Phase 4 – Pages and tools
- [x] Reorder, rotate, delete, duplicate, insert, extract, crop
- [x] Merge, split, images to PDF, PDF to images, extract text
- [x] Compress, watermark, page numbers, password protect and unlock, document details

## Phase 5 – Smart Redact
- [x] Find personal details; mark text or an area
- [x] Truly remove text, image pixels, marks and hidden metadata
- [x] Prove it: re-read the saved file and report

## Phase 6 – Edit
- [x] Edit, restyle, move and delete existing text; add text
- [x] Move, resize, rotate, replace, delete and add images

## Phase 7 – Scan and OCR
- [x] Android camera scanner
- [x] Make scans searchable on Android and Windows

# Refining

Phases 8 to 14 go over the app again in the order it was built, to make it calmer, quicker and more of a piece. No new
features: ideas go to the backlog. Each of these phases does the same six things to its part of the app:

1. **Look.** Three testers with different needs use the real app (`tool/try/`) before anything is changed. Picture every
   screen, count the controls on it and the taps each common task takes.
2. **Take away.** Cut, merge, or tuck away what isn't needed at that moment. What is left is what most people came for.
3. **Settle.** Same words, icons, spacing, order and behavior for the same thing everywhere.
4. **Polish.** Hierarchy, rhythm, motion, and every loading, empty, error and undo state.
5. **Fit.** Phone, tablet, desktop, light, dark, large text, keyboard and screen reader.
6. **Compare.** Before and after, side by side. Fewer controls, no more taps than before.

## Phase 8 – Refine: shared parts and reading
- [x] Dock, sheets, menus, dialogs, messages, buttons, type, icons and motion settled as one set
- [x] First run, library, opening, the viewer, contents, search, reader view, view options, settings
- [x] Keyboard shortcuts on desktop

## Phase 9 – Refine: marking up
- [x] Choosing a tool, its options, picking and changing a mark, stamps and pictures, the list of comments
- [x] Mouse, wheel and arrow keys with a tool in hand; replies to other people's notes

## Phase 10 – Refine: filling and signing
- [x] Moving through a form, choices, making and placing a signature, dates and ticks

## Phase 11 – Refine: pages and tools
- [x] Organize, crop, combine, split; the Tools list; saving, sharing, printing and exporting

## Phase 12 – Refine: redacting
- [x] Finding, marking, checking and applying; the report afterwards

## Phase 13 – Refine: editing
- [x] Text and picture editing, styles, and what is said when something can't be changed
- [x] Typing that looks like the page, going from text to text, several parts at once, lining up, room for longer text

## Phase 14 – Refine: scanning, and the app as a whole
- [x] Scan to saved document in as few steps as possible
- [x] Changing, highlighting and redacting words in a scan, without having to read it first
- [x] Saving says what became of the original, and offers to keep it
- [x] Walk through the ten most common tasks from start to finish, on a phone and on a desktop

# Shipping

## Phase 15 – Ship
- [x] Stress test on awkward real-world PDFs: 373 of them, through the engine and every part of the app
- [x] Start-up time and memory, on every push (`tool/smoke/`). CI's machines stand in for a modest phone and laptop
- [x] Privacy policy, store listing and its pictures
- [x] Signed release builds for Android, with the owner's key, see `docs/RELEASE.md`

## Phase 16 – Downloads
- [x] A Windows installer that needs no administrator, offers Paddlefish for PDFs and removes itself without a trace
- [x] The installer is one window in our own look, light and dark, with one button to press. An update says so, and closes an
  open Paddlefish without losing work
- [x] Everything the app needs comes with it, also on a new PC. CI installs, uses and removes what people download
- [x] A button on GitHub publishes a version, with names that never change and what's new in it

## Phase 17 – Website: foundation and home page
- [x] `site/` with the app's own colors, letters and mark, light and dark, from phone to desktop
- [x] A home page that shows the real app at work

## Phase 18 – Website: the other pages
- [x] Download, always for the newest version, with what to expect while installing
- [x] Guides for the main jobs: read, edit, fill and sign, redact, scan, organize
- [x] Privacy (the same text as in the app), help, what's new, and a page for wrong addresses

## Phase 19 – Website: launch
- [x] Fast on a slow phone, usable by keyboard and screen reader, nothing loaded from anyone else
- [x] Found and shared well: titles, pictures for links, structured data, sitemap
- [x] Checked by CI, and linked from the app, the readme and the store listing
- [x] Live on paddlefish.app

The site shows good pictures of the app. The next four phases let people use it there, on one sheet of paper going down a
river. Everything stays readable without scripts, still without movement when that is asked for, and as fast as before.

## Phase 20 – Website: a document to use
- [x] The first view is a working document: a file that opens, words to highlight, a line to sign, a typo to fix, details to
      redact, paper to change. With mouse, finger and keyboard
- [x] It turns from a window into a phone and back

## Phase 21 – Website: under water
- [x] Black boxes to pull off by hand, and under each a hole in the paper
- [x] "We never see your files", shown with what the visitor just wrote, and with what this page really asked for

## Phase 22 – Website: back up
- [x] What it does, on a phone whose real screens follow the reading
- [x] The bill prints and gets its stamp, and the sheet folds into the fish
- [x] The other pages move along: between pages, in the guides, on the way to the download

## Phase 23 – Website: refine
- [x] Looked over with fresh eyes, on a slow phone, by keyboard and screen reader, in Firefox and Safari's engine
- [x] Words that sound like a person, and room by what matters to most people
- [x] CI uses everything there is to use

## Phase 24 – Website: what a real phone showed
- [x] A closed document says how to open it again, as it was or clean, and leaves no hole in the page
- [x] A signature may be as large as you like, and sits down on its line
- [x] A file on an elastic that springs back into the phone, instead of the visitor's signature a second time
- [x] The boat sails across rolling waves and can be pushed, the sun goes down, and a fish follows
- [x] System, light or dark, in the bar of every page, and by pressing the sun
- [x] Download buttons for Windows and Android, each with a sign

## Phase 25 – Website: fast and easy to find
- [x] The words people type (merge, compress, JPG, OCR, watermark) are where the app does these things, and two more guides:
      pictures and PDFs, page numbers and watermarks
- [x] An honest comparison with Acrobat, with what it does better
- [x] Search results show the site's name, and the address at Vercel leads to the real one
- [x] Measured on a slow phone: the first view is there in under a second, and nothing jumps

## Phase 26 – Website: less, but better
- [x] "Smooth sailing for every PDF", also in the picture that shows with links
- [x] The phone plays: fill and sign, edit, mark up, redact, scan, pages, read. Pick one, pause it, or take the phone over
- [x] About half as long: no bill, no boxes to pull off, and one row of links for everything else
- [x] The boat and the sun stay clear of the words, from phone to wide screen
- [x] Calm, short and factual words on every page, with every step, limit and warning still there
- [x] One list of the other tools under water, no underlines, and no reassurance that nobody asked for
- [x] Paper to PDF, to try: hold the phone over three papers, and find a word in the PDF. It replaces the scan scene

## Out: 1.0.1, the first release, on December 23, 2026
- [x] Windows and Android on GitHub and paddlefish.app, checked file by file, and downloaded with the buttons on the website
- [x] One download with all that Google Play asks for: the app, the logo, the banner, pictures for every kind of screen, and
  texts that the build checks

## Before 1.0.2 – Every way in and out
Two failures that no test had seen, on the first day out, both where the app hands over to Android. So all of those places
are gone through, and nothing is released until they work in the build that people get.
- [x] Results aren't lost when Android closes the app behind a file picker, the scanner or "Save a copy"
- [x] Scanned pages are kept until there is a PDF of them. The scanner's own pictures are taken along, not left behind
- [x] What is shared, saved or renamed has a proper name, however long. No half a file is left when space runs out, neither
  with the user nor with us, and a document that could only be replaced halfway is put back as it was
- [x] On Android 7 to 10, too, a document has its name, and the file picker shows all of the device's storage
- [x] What goes wrong is said in words that help, also when nobody waited for the work, and never in those of the system
- [x] A test uses the shipped app on Android 7, 14, 16 and 17: open, save, share, print, rename, read a scan in all three ways,
  passwords, links, and the app being closed meanwhile
- [x] On 16 and 17 it goes all the way from a photo of a letter through Google's scanner to a saved PDF that can be searched
- [x] Without a scanner the app says why, and leads on to pictures
- [x] Voice Access and other aids that touch the screen for someone can hold and drag, too
- [x] Hundreds of real documents are read, split, merged and signed without a slip
- [x] What a screen reader says is right on every main screen
- [x] Very large scans take no more memory than they must: a new version is written bit by bit, not put together first
- [x] A form is printed with its answers, and cutting off margins leaves its fields
- [x] Pictures of every kind become pages: gray ones, photos stored on their side, HEIC on Android, faxes and scans of many
      pages (`test/fixtures/pictures`)
- [x] Two windows on a PC don't undo what the other keeps, and a file that changed meanwhile isn't replaced unasked
- [x] What testers found that loses work or shows the wrong thing is mended
- [x] What was redacted, or was filled in on a page that went, is gone from the file wherever a form keeps it

## Phase 27 – Every screen
Tablets, foldables, Chromebooks and small windows, as well cared for as phones and PCs.
- [x] Testers use the app at each size: small phone, phone on its side, folded and unfolded, both tablets, half a screen
- [x] Folding, turning and resizing in the middle of anything keeps the place, the words typed and the marks
- [x] Room is used well at every width: dialogs, bars, two pages, organizing pages, the list of documents
- [x] Keyboard, mouse and pen work on Android as they do on Windows, and a hand may rest on the page while the pen writes
- [x] Everything on a screen is apart and has a name for screen readers
- [x] So do the links and form fields in a page, and its words come in whole paragraphs, with headings to jump between
- [x] The fish sits in the middle of its icon, as it does in the store
- [x] A test takes every main screen at every size, so that it stays this way

## Phase 28 – Privacy and terms
Who makes Paddlefish, what it keeps and what we answer for, in words that anyone understands. In the app as on the website.
- [x] The website has a full privacy policy and terms of use, linked at the foot of every page
- [x] The app shows both under Settings, from the same files, with an address to write to. Nobody has to accept anything to
  open a PDF
- [x] Where someone relies on it, the app says what they need to know: signing, redacting, changing a signed document
- [x] Every part made by others is listed with its license, on the website too
- [x] The app, the installer and the website name the same maker
- [x] The help page and the way to report something offer an address that isn't public
- [x] Google Play's questions about data, and its fields for the policy and the contact, match all of this

## Phase 29 – Paper to PDF
Scanning failed on every phone in 1.0.1, and took "Open PDF" down with it. 1.0.2 repairs both. This phase makes sure of the
rest of the way, from the camera to a PDF that can be searched, kept and sent.
- [x] A picker or scanner that fails says why, and never gets in the way of the next one
- [x] The check on Android uses the shrunk release build: it scans, picks a file and searches a scan
- [x] Google's scanner has its own words and a way on when it isn't ready, and when the device has too little memory for it
- [x] Without it, the camera app takes the photos, and the page is found in them
- [x] Nothing that was scanned is lost when Android closes the app behind the scanner, or when reading is stopped
- [x] Pages can be added to a scan, taken again, put in order and turned, without starting over
- [x] Making the PDF counts its pages in whole words on every screen, and its name makes sense later
- [x] Words are found on tilted, creased, dim and closely printed pages, receipts and columns. A set of photos tests it
- [x] Words that stand close are kept apart: "pump and" was read as "pumpand", and "hose, replaced" lost its space
- [x] Testers go the whole way with a stack of paper, and what they stumble over is mended
- [x] The paper is found in photos of all kinds, not only on a clear table: receipts, cards, books, busy desks. A small model
      proposes the sheet and the edges confirm it, all on the device

## Phase 30 – Less, and clearer
The last phase before 1.1.0. Every screen and every word is looked at again, before the words are translated.
- [x] Testers use the whole app first, and once more at the end
- [x] Each screen has one clear main action. What is needed less often waits in a menu, a sheet or a second step
- [x] The same thing looks, is called and behaves the same everywhere: bars, sheets, lists, empty screens, errors, undo
- [x] A guide to the app's language: neutral, formal, short. One word for each thing, no small talk
- [x] Every text in the app follows it, and takes less room than before
- [x] So do the texts for Google Play and the installer, in all their languages
- [x] Tools and options have the names that people know from other apps: Annotate, Flatten, Properties, Sepia
- [x] Settings in familiar groups, and second lines only where they say something the label can't
- [x] The privacy policy and the terms in legal language, with the usual sections
- [x] The website's guides and help use the new names, and say what 1.1.0 can do. They go into `main` right before the
      release, as the website describes the version that is out

## Phase 31 – Website, plain and professional
After 1.1.0 is out.
- [x] Every page neutral and shorter: home, download, help, the comparison with Acrobat, all guides
- [x] Familiar page patterns, and nothing that sells or dramatizes
- [x] "How it talks" in `DESIGN.md` says so
- [x] The legal texts are read once more, next to what the app and the website do by then

## Phase 32 – Every language
The app speaks the ten languages of its store listing: Spanish (Latin America and Spain), Portuguese (Brazil), French, German,
Italian, Dutch, Polish, Indonesian and Turkish. After "Every screen", because longer words need the room, and after "Less,
and clearer", so that each text is translated once.
- [x] All words live in one place per language. The app follows the system's language, and can be set to another
- [x] Dates, numbers, sums in forms and paper sizes as people there write them
- [x] Redacting finds each country's addresses, dates of birth, ID and tax numbers
- [x] Every signature style has all the letters. Two of them lack Polish and Turkish ones
- [x] Each language is read in the app, on its screens, by a tester who hasn't seen the English
- [x] A test finds missing words and words that don't fit
- [x] The Windows installer speaks them too. The store texts and the website say so with the release

## Phase 33 – Every script
Japanese, Korean, Chinese, Hindi and Arabic.
- [ ] Scans are recognized in these scripts, without making the app much bigger for everyone else
- [ ] Typing on a page works in them, and Arabic runs from right to left, in the app as on the page
