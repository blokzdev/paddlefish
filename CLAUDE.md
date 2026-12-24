# Paddlefish

A free PDF viewer and editor for Android and Windows. Private by design: no accounts, no ads, no
tracking, and documents never leave the device.

Read these before starting work:

1. `docs/ROADMAP.md` – phases and what is done. Continue from the first unfinished item.
2. `docs/ARCHITECTURE.md` – how the app is put together, and the rules that keep edits safe.
3. `docs/DESIGN.md` – visual identity, tokens, interaction patterns.
4. `docs/DECISIONS.md` – settled choices. Don't reopen one without new evidence; append, don't rewrite.
5. `docs/BACKLOG.md` – ideas parked until after v1.
6. `docs/NOTES.md` – what took long to find out: quirks of the tools, tests, CI and git. Add to it as you go.

## How we work

- Claude leads as architect, engineer and designer, working phase by phase. Surface only major decisions.
- Finish a phase end to end (engine, UI, states, tests) before starting the next.
- Refining phases open with tester agents who use the real app (`tool/try/try.sh`, brief in `tool/try/TESTERS.md`) and
  haven't seen the code. They report, the lead decides.
- Write down what was hard to find out in `docs/NOTES.md`, right away.
- Unsure whether something belongs in v1? Put it in the backlog and move on.
- Every phase ends with: analyzer clean, tests green, screens looked at (`tool/shots.sh`), roadmap ticked, commit, push.
- Every change follows the table "What a change needs" in `docs/RELEASE.md`, so that store, website and guides stay true.
- Claude handles releases by default, along the checklist there: say which version is going out and send the link to its
  run, then confirm that it is out, that the website's buttons lead to it, and what changed for Google Play. If anything is
  off, stop and ask first.
- Never commit model names or secrets.

## Engineering principles

- **KISS / YAGNI.** The simplest clean design that solves today's real problem. No speculative abstraction.
- **Single responsibility.** UI, state holders, domain logic and data stay small, focused and separate.
- **Pragmatic DRY.** Never duplicate business logic or state. For UI, prefer clarity until the third repeat.
- **Single source of truth.** The open PDF is the truth. Derive UI state from it; don't mirror it.
- **Real functionality only.** No stubbed UI, no fake data, no buttons that do nothing.
- **Every state handled.** Loading, empty, error, retry, offline, rotation/lifecycle, back navigation.
- **Fail clearly, recover gracefully.** Never swallow an error. Destructive actions get undo or confirmation.
- **Private and secure by default.** No secrets in code, validate input, least-privilege permissions.
- **Surgical edits.** Don't break or silently drop working features.

## Design principles

- **Tap a PDF and it opens.** No setup, no sign-in, no wall of options.
- **Less is more, hidden until needed.** Calm primary screens; secondary controls live in sheets, menus
  and popovers that appear in context.
- **Distinctive, never boilerplate.** Use the tokens in `lib/ui/tokens.dart` and shared widgets in `lib/ui/`.
- Clear hierarchy, generous spacing, strong contrast, 48 dp touch targets, edge-to-edge, phone to desktop.
- Smart defaults over configuration. Crisp, sentence-case microcopy that says what happens.

## Commands

```bash
flutter pub get
flutter analyze
flutter test                      # runs against the real PDFium on Linux
tool/shots.sh                     # renders real screens to build/shots/*.png (arrives with the first screens)
flutter build apk --release       # Android
flutter build windows --release   # Windows only (GitHub Actions does this)
```
