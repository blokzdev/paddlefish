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
