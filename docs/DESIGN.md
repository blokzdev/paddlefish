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
- **Side content** (chapters, pages, bookmarks, marks, search matches) is a bottom sheet on phones and a side panel from
  900 dp. It follows the page being read.
- **Menus and options** are a bottom sheet on phones and a card beside the control that opened them on wide screens.
- **The way back**: any jump (a chapter, a link, a match, a page number) offers "Back to page 4" until reading goes on.
- **Reader view** shows just the words, in columns joined in reading order, without running titles and page numbers.

## The website

The app's own look, with more air. One idea per section, and real screens instead of drawings of screens. A section may
do one thing with a wink, like the bill over $0.00, but it has to make a point. How much room something gets follows how
much it matters to most people: redacting is one slip of paper, not a chapter. Guides use the exact words of the app, so
when one changes, look for it in `site/src/guides`.

**One river runs down the page.** The document floats on it, below the surface is what nobody sees (your files), and at the
bottom the sheet folds into the fish. Everything is flat cut paper, moved by scrolling or by hand.

- What can be tried is tried on the thing itself: pull the box off, sign the line. No switch or tab beside it.
- Motion follows the hand or the scroll, or runs once when it comes into sight. Nothing loops, except the fish's tail.
- It has to work by keyboard, stand still with "reduce motion", and read well without scripts.

**How it talks.** Like someone who made a useful thing and tells a friend about it.

- Start from what the reader is doing ("Open the form, fill it in, sign it"), then say what the app does there.
- Lead with what you get. What the app leaves out (accounts, ads, trials) is said once, in its own section.
- Whole, ordinary sentences with "you" and "we". Contractions are fine.
- Say it once and stop. No line that sums up the one before, no "It isn't X. It's Y.", no "No this, no that, no other".
- No threats and no drama. A plain fact ("the words underneath can still be copied") does more.
- Read it out loud. If you wouldn't say it to someone across a table, write it again.

## Rules
- One primary action per screen.
- Sentence case. Buttons say what happens ("Save a copy", "Remove for good").
- Undo beats confirm. Confirm only when something cannot be undone.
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
- Tooltips name the key that does the same, wherever there is a keyboard.
- Minimum target 48 dp. Text contrast at least 4.5:1 in both themes.
