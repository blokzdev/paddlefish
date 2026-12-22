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
- The document is the interface. Tap the page to hide everything else.
- **The dock**: one floating bar at the bottom centre, on every screen size. In reading mode it offers the modes
  (Mark up, Fill & sign; on wide screens Edit and Redact too, which phones keep in the menu). Entering a mode morphs the
  dock into that mode's tools, with a close button to get back. There is never a second toolbar.
- **Style popover**: colour, thickness and opacity appear above the dock only when the active tool uses them.
- **Side content** (thumbnails, outline, bookmarks, comments) is a bottom sheet on phones and a side panel from 900 dp.

## Rules
- One primary action per screen.
- Sentence case. Buttons say what happens ("Save a copy", "Remove for good").
- Undo beats confirm. Confirm only when something cannot be undone.
- Motion: 180 ms for small changes, 260 ms for the dock morph. Respect "reduce motion".
- Minimum target 48 dp. Text contrast at least 4.5:1 in both themes.
