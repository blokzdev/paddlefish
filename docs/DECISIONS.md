# Decisions

Append only. To overturn a row, add a new one that says why.

| # | Decision | Why |
|---|---|---|
| 1 | Paddlefish is a separate app; DocuMink is reference only | DocuMink put a vault, passphrase and AI chat in front of the document |
| 2 | Flutter, one codebase for Android and Windows | Strongest free cross-platform PDF base (`pdfrx`), full control of design, light on weak laptops |
| 3 | PDFium (via `pdfrx`) is the only PDF engine | Permissive licence, Chrome-grade rendering. MuPDF is AGPL or paid |
| 4 | Edits go straight into the open PDFium document | One source of truth: what you see is what gets saved. No overlay copy to drift out of sync |
| 5 | Marks are standard PDF annotations | They stay visible and editable in Acrobat, Edge, Preview and others |
| 6 | The user's original file is untouched until they save | We edit a private working copy |
| 7 | Plain `ChangeNotifier` controllers, no state-management package | Few controllers, clear ownership. A package would add ceremony, not clarity |
| 8 | No network permission needed for any core feature | Privacy we can prove, not just promise |
| 9 | On-device AI rewriting waits until after v1 | Viewing, marking, filling, organising and redacting must be excellent first |
| 10 | Password protection is our own last pass over the saved file (AES-256 R6), with `pointycastle` for AES | PDFium has no way to write encryption, and it is the only engine (3) |
| 11 | Tools that make new files never change the open document | Splitting, exporting or shrinking should be safe to try |
| 12 | Page content that exists is changed in the file's own instructions, never by letting PDFium write the page anew | PDFium's writer drops gradients, patterns, soft masks, letter spacing and Type 3 text. "Make a smaller copy" lost a gradient that way before this rule |
| 13 | A page that can't be redacted exactly becomes a picture of itself with the boxes painted in | Nothing can hide in a picture. Losing selectable text on one page beats leaking a name |
| 14 | Redacting always removes hidden details too, and says so | People expect the whole file to be safe, not only what they can see |
| 15 | Edited text keeps the document's own font wherever that font has the letters; otherwise Arimo, Tinos or Cousine stand in, and the app says so | The page should look untouched. These three match the widths of Arial, Times New Roman and Courier New, which most documents use |
| 16 | An edit that would change anything else on the page is refused | Every edit draws the page before and after and compares the rest. A clear "can't change this part" beats quiet damage |
| 17 | Each edit makes a new copy of the file, and undo goes back to the old one | Edits rewrite the page's instructions, which can't be done inside PDFium's open document. History is capped by size |
| 18 | Scans are read by ML Kit's bundled Latin reader on Android and by the reader built into Windows | Both work offline and cost nothing. ML Kit's usage reporting is taken out of the app, and there is no internet permission for it anyway |
| 19 | What is read goes behind the page as unseen text, in a font of our own with four block shapes | It is standard PDF, so search, copy and redaction work here and in every other viewer, and the page looks exactly the same |
| 20 | On scans, redaction takes whole words plus a margin | Where one letter ends inside a scanned word is an estimate. A sliver of a digit is a leak |
| 21 | Paper is scanned with the scanner in Google Play services | It finds edges, straightens and cleans pages better than we could, and Paddlefish needs no camera permission. Phones without Play services are told it isn't available |
| 22 | Before each refining phase, testers who haven't seen the code use the real app, and what they stumble on sets the work | Their first round found bugs and dead ends that tests and pictures had missed |
| 23 | Night turns paper near black and leaves photos alone, except in scans, where the whole picture is turned dark with its hues kept. The bars go dark too | One bright page or bar at night defeats the point. The file never changes |
| 24 | Search treats line breaks, hyphenated words, spaces and quote marks loosely | People type what they read, not how the file stores it |
| 25 | A tap on a mark picks it, whatever tool is in hand, except a pen's or a tick's | Nobody puts a tool down first. Testers kept adding a second note on top of the one they wanted to read |
| 26 | The eraser rubs out pen strokes only, one at a time | It took a stamp and a paragraph of text along with a scribble. Other marks are picked and deleted |
| 27 | Pen strokes made in one go are one mark | A word written by hand should move, change color and undo as a word, not as nine lines |
| 28 | A note keeps what was typed however its sheet is closed | Losing words is worse than one undo too many |
| 29 | Someone else's note can be answered or deleted, not reworded | Editing it put the reader's words under another person's name |
| 30 | Selected words offer Comment in the dock; Redact moved to the menus | "Redact" on a selected word led testers into a mode they hadn't asked for |
| 31 | What is being worked on is kept clear of the dock by pushing the whole page area up, not by scrolling | The last lines of the last page can't scroll any further, and afterwards everything is back where it was |
| 32 | Form scripts are never run. We recognize the common ones (dates, numbers, sums) and do the same ourselves | Running code from a file is a risk, and nearly every real form uses the same few ready-made scripts |
| 33 | A field's name is read off the page beside it when the form gives none, or a useless one | "topmostSubform[0].f1_02[0]" tells nobody what to write |
| 34 | One stop per question: copies of a field and the buttons of one choice count as one. What is left is always shown, required ones first | Testers couldn't tell how much was left, and walked through the same answer three times |
| 35 | Signature and date go where the reader taps, then the tool is down and the mark is picked | Testers stacked dates, and a second signature landed on top of the first |
| 36 | A plain text field labeled "Signature" is signed, not typed in, unless the reader asks to type | That is what most forms mean by it |
| 37 | Tapping a field while reading starts filling in, and Done goes back to reading | Filling in one field shouldn't take entering and leaving a mode |
| 38 | Saving never insists on required fields, but says how many are empty | People save half-done forms all the time |
| 39 | "Flatten" is called "Make final", and Share offers a final copy when there is something others could change | Nobody knew the word, and sending a copy is when it matters. The open document stays editable |
| 40 | An empty field gives up its background color while a signature stands on it | Chrome and others draw fields over everything else, so the signature would be hidden in the very file that gets sent |
| 41 | A tool that makes files hands over the files themselves, to a folder or the share sheet. No zip | Testers saved "pages.zip" and then couldn't find the pictures in it |
| 42 | Cropping hides and can always be taken back, and the frame counts from the whole page. Redacting and "Remove hidden details" delete what lies beyond the edges | Most readers crop to tidy up. Whoever removes something for good means all of it, and a cropped name was still in the file |
| 43 | Page numbers and watermarks we print are marked as ours, so new ones replace them and they can be taken off | Adding twice stacked them, and the only way back was undo |
| 44 | Chapters lead to what is left of them when pages go, and one without pages goes too | A list of chapters that opens the wrong page is worse than a short one |
| 45 | While scrolling, wide pages are shrunk to the width most pages have | One landscape map made every letter page tiny |
| 46 | Redaction stops when a page can't be read at all | What can't be looked at can't be called clean |
| 47 | Once a redacted document is saved, undo stops at the redaction. Until then it can be undone, and the boxes come back | A tester undid after saving, saved again, and the names were back in the file called "(redacted)" |
| 48 | Saving over a file after redacting asks first, and suggests a copy | Replacing the original can't be taken back, and most people want to keep it |
| 49 | In redacting, a tap marks a word or picks a box. Boxes have an undo of their own, in step with the document's | A stray tap used to take a box off without a trace |
| 50 | A filled shape over the page says that it only hides, and offers to redact instead | Two of three testers looked in Mark up first, and a filled box looks just like redaction |
| 51 | Four groups of four digits count as a card number even if the check digit is wrong | One tick too many is easily taken off. A number we missed gets sent |
| 52 | A paragraph that gets longer pushes down what is below it in its column, if the page has room. Otherwise it runs over what is there, and the app says so | People expect it from every word processor. Covering the next paragraph without a word was the most common surprise |
| 53 | Items of a list, lines of a table and paragraphs of a justified text are read as what they are, and new text keeps their edge | Testers changed one price and it no longer lined up |
| 54 | With a mouse one click types where it lands and a drag moves; with a finger a tap picks and another one types | A mouse points exactly and shows what is under it. A finger doesn't, and typing brings up a keyboard |
| 55 | Typing goes on wherever the reader taps next, or with Tab, and keeps what was typed. Only Cancel throws it away | Changing ten prices took forty taps |
| 56 | A picture that fills the page isn't picked by a tap. A right-click or holding still reaches it | On a scan, every tap picked the whole page, and a drag moved it away |
| 57 | While typing, letters are fitted in size and spacing until lines break where the page breaks them | We type with a stand-in font. Lines that jump when typing starts look like damage |
| 58 | Edit is in the phone's dock and offered on held words | It is what people open the app for, and nobody found it in the menu |
| 59 | A changed scan stays a picture. New words are drawn into it in type that comes close, and words that stay are moved as they are, ink and all | Turning a scan into real text puts every mistake of the text reader on the page, where nobody looks for one |
| 60 | What is made (a scan, joined files) opens at once as a PDF that hasn't been saved, and is kept as a draft from the first moment | People want to see it, and often fix it, before they decide on a name. Three taps to a saved scan |
| 61 | A scanned page is read when its words are needed, without asking. That is no step to undo and nothing to save | Nobody should have to know what OCR is before a word can be highlighted, changed or redacted |
| 62 | Words that a scanner left beside where they are seen are quietly put under their ink. On a page where that fails, redacting makes a picture of it | Highlighting, searching and above all redacting go by those words. A box over the ink used to leave the word in the file |
| 63 | Ctrl 0 shows the whole page, Ctrl 1 the actual size, Ctrl 2 the full width | The keys people know from Acrobat |
| 64 | At a computer, "Save as" tools go straight to the save dialog and offer Share afterwards. A phone asks which of the two | A menu entry that says "Save as pictures" has already been told to save |
| 65 | Words tied to a mark or to a spot on the page are all "comments" | "Note", "Comment" and "Marks" for one thing had testers look in the wrong place |
| 66 | What we save is packed as tightly as it came, and tightly if we made it | PDFium writes everything out in full. A file of 100 KB came back as 700 after one highlight |
| 67 | One privacy text, `docs/PRIVACY.md`, is what the app, the stores and the repository show | Three versions would drift apart, and one would be wrong |
| 68 | A field gives up its paint for good once anything is put on it, whether it is empty or filled in. Undo brings it back. Goes further than 40 | Readers draw fields over everything else, so a circle around an answer vanished just like a signature did |
| 69 | A PDF without pages isn't opened. A page that can't be read is an empty sheet among the others | The rest of the document is still worth reading |
| 70 | Every run of the app has a work folder of its own, claimed with a lock. The next start clears those nobody holds | A closed window left its copy of the document for a day. With large scans that filled a small disk, and nobody expects us to keep copies |
| 71 | CI starts the release builds and opens a document in them | Android's release build has unused code taken out, which can break what works everywhere else |
| 72 | The website lives in `site/` in this repository, made with Astro into plain files. No statistics, no cookies, nothing from other servers | It shares the privacy text, colors, letters and pictures with the app, and they change together. A private app with a tracking website would be hard to believe |
| 73 | Windows gets an installer for one person, not a zip. It offers Paddlefish for PDFs and asks about your data when it is removed | A PDF app is one you double-click a PDF to reach, and a zip can't arrange that. For one person, no administrator is needed |
| 74 | Downloads are GitHub releases, made by CI from a tag. The Android app is only among them once it is signed with the real key | An app signed with a throwaway key can never be updated, only removed, and its data with it |
| 75 | The home address is https://www.paddlefish.app, and the short one leads there | One address, so links and search results don't split up |
| 76 | One signing key for the website and Google Play, made and kept by the owner. Play gets a copy of it instead of making its own | With two, nobody could move from one source to the other without removing the app first. Whoever holds the key can publish in our name, so it is only on the owner's computer, in backups and in GitHub's secrets |
| 77 | The website runs scripts of its own, for things to try. Its rules still let no page contact anyone, us included, and every page can be read without them | Using a document says more than a picture of one. That a page can't send away what you write in it is the app's own point, and here the browser enforces it |
| 78 | The download buttons carry the Android robot with its credit, and for Windows a PC of our own instead of Microsoft's logo | Microsoft's guidelines (February 2026) ask for a licence for any use of the logo or symbol. The word next to it says enough |
| 79 | One page compares us with Acrobat, by name, with its prices and with what it does better. Facts come only from Adobe's own pages, with the day they were read | People search for it, and a fair table answers them. A page that hides what we can't do would be found out by the first person who needs it |
| 80 | No stars or ratings in the data for search engines until there are real ones, and no files made only for AI search | Google shows an app with stars only if they are real, and says that it ignores such files |
| 81 | The phone on the first page plays seven scenes, and belongs to the visitor from the first tap on it | Few people try a document before they know what it can do. Watching shows that in a minute, and picking a name in seconds. The scenes use the real document, so nothing shown is made up |
| 82 | The first page is about half as long. The bill, the black boxes to pull off and the long list of uses are gone, or are scenes now | They said again what the first lines and the phone already say |
| 83 | Our APKs carry the same version code as the bundle for Google Play. Flutter's extra thousands per processor are switched off | With 2001 on a phone, Android refuses the store's 1, and a published code can never go down again. The same key alone wouldn't have let anyone change over |
| 84 | The installer asks nothing. One window, one button, and at the end the offer to open the app or to choose it for PDFs | Folder, Start menu group and "ready to install" are questions about our work, not theirs |
| 85 | No MSI. The one `.exe` installs for a person, and silently for an administrator (`/VERYSILENT`) | An MSI needs the same paid certificate to go without a warning and brings no updates either. It would be a second thing to test, for companies nobody has heard from yet |
| 86 | Words about the app lead with what it does, not with "free, no ads, no account". The list "What you won't run into" is gone from the home page | It was said on nearly every page and in the installer, and pushed aside what sets the app apart. Google Play doesn't want such words in a listing anyway |
| 87 | A release starts with a button on GitHub, not with a pushed tag. The run makes the tag from `pubspec.yaml` | It works from a phone, there is no version to type twice, and nobody can publish by accident while pushing |
| 88 | One download has all that Google Play asks for. Its texts live in `docs/STORE.md` alone, and the build stops if they weren't read for the app's version or are too long | Texts in a store grow old unnoticed. Uploading by itself can come once the app is there; the first time has to be done by hand anyway |
| 89 | `docs/RELEASE.md` says what each kind of change needs besides the code, and is the one checklist for a release. Two scripts do its checks: `tool/check_release.py` looks at what was published the way people get it, `tool/store/changed.py` says what to upload to Google Play again | The app, the website, the store and the owner's copy tell the same story, and drift apart when keeping them together is left to memory |
| 90 | Terms of use and a full privacy policy, by Blokz Development Co., in plain words, from one file each in `docs/`. No arbitration, no "I agree" before a PDF opens, no cookie banner | Google Play wants a policy that names the maker, says what is kept and how to ask. The GDPR wants the reason for handling website addresses and emails. A remembered light or dark setting that someone chose needs no consent ([Opinion 04/2012](https://ec.europa.eu/justice/article-29/documentation/opinion-recommendation/files/2012/wp194_en.pdf), 3.6), and neither do we collect anything else to ask about |
| 91 | A form that comes twice in one file (XFA) is saved with one copy, the one everybody can read. The permit for old versions of Acrobat Reader goes with it | Acrobat prefers the second copy, so answers filled in here didn't show there. The permit is void in a changed file, and Acrobat warns about that at every opening. An author's restrictions without a password aren't kept either then, as with every change to pages |
| 92 | Saving over a document that somebody signed digitally asks first, and offers a copy. Paddlefish doesn't check such signatures or make them | Any change ends what the signature proves, and people can't see that. Checking one properly needs certificates from the internet, which the app never uses |
| 93 | The website speaks calmly and briefly: what the app does, once, without asides. "Smooth sailing for every PDF" stays, and the only joke is on the page for wrong addresses | The friendly voice said the same thing several times and made people read more to learn less. Readers scan, and trust plain facts more than persuasion ([Nielsen Norman Group](https://www.nngroup.com/articles/concise-scannable-and-objective-how-to-write-for-the-web/)). Steps, limits and warnings weren't cut |
