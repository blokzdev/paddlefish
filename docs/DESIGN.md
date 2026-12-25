# Design

## Idea
A paddlefish glides along a river with a long flat paddle, sensing what others miss. The app should feel the same:
quiet, smooth, streamlined, with the tool appearing exactly when it is needed.

## Identity
- **River** (deep blue-green) is the brand and primary action colour.
- **Roe** (warm orange) is the single accent. Use it for selection, live state and the one thing to notice.
- Surfaces are cool, like wet stone. No gradients behind content, no glass, no glow.
- Headings: Bricolage Grotesque. Everything else: Instrument Sans. Both bundled, so nothing is fetched.
- The mark is one sheet of paper, folded once along its length, that happens to be a paddlefish: long tapering nose, forked
  tail, no eye. White and roe on river, or river and roe on white when the system is light. Windows and the store use the
  river version. Source and renderer: `tool/brand/`.

## Layout
- The document is the interface. Reading on tucks the bars away, scrolling back or a tap brings them out. On wide
  screens only the dock goes, and near the bottom edge the mouse brings it back. With a screen reader nothing hides.
- **The dock**: one floating bar at the bottom centre, on every screen size. In reading mode it offers the modes
  (Mark up, Fill & sign, Edit; on wide screens Redact too, which phones keep in the menu and at the end of Mark up).
  Entering a mode morphs the dock into that mode's tools, with a close button to get back. There is never a second toolbar.
- **Style popover**: colour, thickness and opacity appear above the dock only when the active tool uses them.
- **Side content** (chapters, pages, bookmarks, annotations, search matches) is a bottom sheet on phones and a side panel from
  900 dp. It follows the page being read.
- **Menus and options** are a bottom sheet on phones and a card beside the control that opened them on wide screens.
- **The way back**: any jump (a chapter, a link, a match, a page number) offers "Back to page 4" until reading goes on.
- **Reader view** shows just the words, in columns joined in reading order, without running titles and page numbers.

## The website

The app's own look, with more air. The first page is short: the phone, a list of what else there is, a scanner to try, the
download. Whatever wants a section of its own has to say something the phone can't show. Guides use the exact words of the
app, so when one changes, look for it in `site/src/guides`.

**The phone plays, until you take it.** Six short scenes, one for each thing people come for, on the same document and with
the same buttons a visitor gets. A finger shows what is done.

- One round by itself, then it rests. A scene that somebody picked plays alone. Its name is a tab that fills up as it
  plays, and next to the names is the button to pause. Out of sight, it stands still.
- One tap on the phone and the document is theirs, as far as the scene has come. That tap does what it was meant to do.
  The arrow in the corner leads back to the show.
- With "reduce motion" nothing plays: picking a scene shows how it ends.
- A scene is ten seconds at most, ends on something to look at, and shows nothing the app can't do.

**Paper to PDF is done by hand.** Below the river is a table with three papers, and a phone to hold over them.

- The phone's screen is a hole, so what is in it is the table itself. Corners reach for the page that is in sight and end up
  on its own, whichever way it lies. Whoever holds still gets the picture, as with the real scanner.
- With a mouse the phone moves. With a finger the table slides under it, because a phone would hide the table on a phone.
  With the keyboard, or a tap, one picks a page.
- The first page is scanned without anyone asking, once, to show what this is. The others are the visitor's.
- It ends with what the scan is good for: one PDF, and a word that is found in it, marked as in the app.
- It shows what Google's scanner does by itself: find the edges, take the picture, lay the page straight. No creases that
  vanish and no stains that are wiped away.

**One river runs down the page.** It stays at the foot of the screen while the document passes. The boat sails across, the
sun goes down, and then you are below the surface, where the other tools are. It ends at the shore, with the table. At the
bottom the sheet folds into the fish. Everything is flat cut paper, moved by scrolling or by hand.

- What can be tried is tried on the thing itself: sign the line, black out the number.
- Motion follows the hand or the scroll, or runs once when it comes into sight. Nothing loops, except the fish's tail.
- The boat and the sun never stand behind words that have to be read. They wait until there is room for them. The light
  water may, the dark water not.
- What moves can be touched: the boat is pushed, the water ripples, the fish comes to see who is there and stays clear of
  the list. None of it stands between a reader and the words, so text never waits for it.
- Light and dark follow the system. The menu in the bar has all three by name (System, Light, Dark), because an unnamed
  middle position tells nobody that it means "system". Pressing the sun is the short way.
- Signs of other companies follow their rules. The Android robot needs its line of credit (in the footer), the Google Play
  badge waits until the app is there, and the Windows logo needs a licence, so Windows gets a PC drawn by us.
- It has to work by keyboard, stand still with "reduce motion", and read well without scripts.

**How it talks.** Calm, short and factual.

- Say what it does, then stop. One idea per sentence. Vary how long they are: a claim and a clipped proof, over and over
  ("Windows 10 and 11. No administrator needed."), sounds like a machine.
- State facts. No persuading, no rhetorical questions, no asides, no drama. A plain fact ("the words below it stay in the
  file") does more.
- Say a thing once per page, where it matters most.
- Headings name the topic. Buttons and links name what happens.
- Tools, guides and tables use the app's names ("Compress", "Set password"), so that people find in the app what they read
  about. A guide's long title may use the words people search for.
- "You" is the reader. "We" is only for what we as makers do or promise. Contractions are fine.
- What few people need, such as checksums, is folded away under its usual name.
- Never shorten away a step, a limit or a warning.
- "Free" goes where people decide: the titles search engines show, the download page, and one answer in the help. Never in a
  store listing. No lists of what the app doesn't have.
- Privacy is explained where people ask: in the policy and the help, and in one line for search engines. No reassurance on
  every page ("nothing is uploaded", "has no permission to go online").
- Leave out what makes copy sound generated: "not X but Y", lists of three by habit, headlines that would fit any other
  app, a last sentence that sums up the ones before it.

**What it doesn't use.** Underlines, one word of a title in another color, small labels above titles, grids of cards with
an icon on top, colored edges on boxes. Links are semibold and in the river's color, because color alone isn't enough
inside a sentence. A link that stands beside bold names of buttons gets a line of its own.

## Rules
- One primary action per screen.
- Sentence case. Buttons say what happens ("Save a copy", "Delete").
- Undo beats confirm. Confirm only when something cannot be undone.
- What is always there stays where it is: Save, Undo and More keep their places while someone works. What has nothing to do
  right now is dimmed, not gone.
- A tool starts with its kinds and colors. Finer settings wait behind "Adjust".
- X lets go of what is selected ("Deselect"). A check mark ends a job ("Done").
- A hint above the dock lets clicks through to the page below it.
- Files that can't be used are named, and the others are taken all the same.
- Motion: 180 ms for small changes, 260 ms for the dock morph. Respect "reduce motion".
- In sheets the main button is as wide as the sheet. In dialogs it sits last, or on top when the buttons must stack.
- Text may be up to twice its usual size. Choices side by side turn into two rows, then a list. Nothing is cut off that
  can't be read elsewhere.
- Long file names keep their end in sight ("Doctor… (redacted)"), because that is where copies differ.
- Notes appear above the dock and its options, never over them, and stay longer the more there is to read.
- What is written on a page has the page's size. Only the app's own words follow the text size of the phone.
- With a mouse: what is under it lights up, one click acts, a drag moves, Shift or Ctrl adds, a right-click offers what else
  there is. With a finger: a tap picks, another opens, holding adds.
- A hint is there until the reader has done it once, and again when something they tried can't work. Then it says why.
- A pen on the page wins over the hand beside it. Its other end rubs out. Once a pen has been used, fingers no longer draw,
  but they still tap, move and zoom.
- With keys, an orange ring shows where you are, on every button. Nothing needs a mouse: Tab goes on, arrows go around
  inside, Esc goes back, and the menu key opens what a right-click would.
- To a screen reader a page is its paragraphs, its headings to jump between, and its links by their words.
- Tooltips name the key that does the same, wherever there is a keyboard.
- Minimum target 48 dp. Text contrast at least 4.5:1 in both themes.

## The app's words
Neutral, formal and short, so that they read the same to everyone and translate well. The website may sound a little
warmer (above); names of buttons and tools are the same in both.

- **Familiar first.** Use the name and the place that the PDF apps, Android and Windows share. Make up a name only if there
  is none.
- **Labels** are one to three words. A verb for what acts ("Combine files"), a noun for what opens ("Page numbers"). They
  carry no full stop.
- **A line below a label** only when the label can't say it: a limit, a consequence, where something goes. Without a full
  stop.
- **Questions** name the action in two or three words, and the button repeats its verb: "Discard changes?", "Discard".
- **Messages** say what has happened, not what was done to make it happen: "Page 3 removed". Details that need no action
  are left out.
- **Errors** say what isn't possible, then the way out if there is one: "This folder is read-only. Choose another."
  Whenever something failed halfway, they add "No changes were made."
- **Empty screens** say what will be there, in one line.
- No contractions, exclamation marks, jokes or metaphors. No "please" and no "sorry". Hardly any "you", never "we", and
  Paddlefish doesn't talk about itself.
- Nothing is praised or promised. Never shorten away a limit, a loss or a warning.

- **The privacy policy and the terms** are legal texts: numbered sections, defined terms, neutral sentences, no asides.

- **Other languages** follow the same rules, with the words that Acrobat, Google and Microsoft use there, not word for word.
  They are formal and impersonal. A button on a narrow phone has room for about 20 letters.

One word for each thing:

| Word | For | Instead of |
| --- | --- | --- |
| Delete | content that is gone afterwards | |
| Remove | something taken off a list, or a property such as a password | take off |
| Discard | unsaved work | throw away |
| Clear | emptying a field, a form or a list | |
| Select | pages, text, things on a page | pick, choose |
| Choose | a file, a folder, an option | |
| Create | a new PDF or file | make |
| text | what is written in a document | words |
| Recognize text | turning scans into text | read, OCR, make searchable |
| place | what is marked for redaction | box |
| personal data, hidden data | what redaction finds, what a file says about itself | details |
| document, file | what is open, what is stored | |
| picture, photo | any image, one from the camera | image |
| Rotate | pages and pictures | turn |
| Annotate, annotation | highlights, drawings, comments, shapes, stamps | mark up, mark |
| Flatten | making answers and annotations part of the page | make final, lock |
| White, Sepia, Dark | page colors | paper, warm, night |
| Continuous, Single page, Two pages | page layouts | scroll |
| Properties | what a file says about itself | details |
| Author name | who is noted on annotations | name on comments |
| history | documents, stars and bookmarks the app remembers | document list |
