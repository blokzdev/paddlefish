# Backlog (after v1)

- When the app is on Google Play: its official badge first on the download page, because the store brings updates by itself,
  and below it the APK from us. Both carry the same key, so people can change over.
- Once the app is on Google Play: a release that uploads itself to a test there, with its texts and pictures. It needs a
  service account from the owner's Play Console.
- Paddlefish in the Microsoft Store, as an MSIX package that CI builds. Joining and signing are free, updates come by
  themselves, and nobody sees a warning. It needs the owner's developer account. After that, `winget`.
- On-device AI, tiered by phone capability: rewrite and simplify text, summarise, ask the document. Port Mink's
  grounding check so invented names and numbers are rejected.
- On Windows, a title bar that follows the theme chosen in the app. It follows Windows.
- Encrypted vault with fingerprint unlock.
- PDF to Word / Excel, and Office to PDF.
- Certificate-based digital signatures and signature validation.
- Compare two PDFs.
- Forms: calculations beyond simple sums, fields that switch others on or off with scripts, a real appearance for a
  dropdown after "Make final" (PDFium leaves its gray arrow), and changing the ink of a signature made from a picture.
- Form creation: add new fields to a page.
- Editing: text and pictures inside nested drawings, scripts that join or run right to left (they can be moved and
  deleted, not typed), a stand-in font for Chinese, Japanese and Korean, underlines and links that follow their text, bold or color
  for part of a text, and seeing the original while changing it.
- Cropping a picture that is part of the page (pages can be cropped, pictures can't).
- Optional sync through the user's own Drive or OneDrive.
- More languages: Portuguese for Portugal, the Nordic ones, Czech, Romanian, Vietnamese, and those in other scripts (Phase 33).
- The privacy policy and the terms in other languages, once a lawyer has read them.
- Store pictures in every language, together with uploads to Google Play by GitHub: by hand it would be some 80 pictures
  with every version. And the website in the languages that its visitors read.
- iPhone, iPad and Mac.
- Joined files: a chapter for each, with its own chapters under it, and keep forms fillable on copied pages.
- Start a blank document.
- Several documents side by side: tabs or windows on desktop.
- "Show in folder" on Windows, and a way to rename the document that is open.
- The list of files to combine, kept when Android closes the app. A way back to it after creating the PDF.
- Settings that reach the other open windows on a PC. Until then, the last window to change one keeps its version of all.
- Selecting text past the edge of the window, scrolling along.
- Marks: picking several at once, copying between documents, bringing one to the front, searching and sorting the list, and real
  threads of replies (PDFium can't link one mark to another, so a reply is added below the words it answers).
- Redaction: labels on the boxes ("Private", a legal code), saving marked boxes for a colleague to check first, exact cuts in see-through pictures and LZW-packed pages, and
  finding names without being told them.
- Photos of paper: our own camera screen that outlines the sheet while aiming and takes the photo by itself, for devices
  without Google's scanner, which does this already. It needs the camera permission, which nothing in the app asks for now.
- Scans: scripts other than Latin on Android (each adds a model to the app), a language choice on Windows, and finding
  words inside photos on pages that also have real text. Changing words in scans made of layers (a sharp black and white
  one over a soft background), as some office scanners and archives write them.
- Printing several pages on one sheet, or as a booklet. Printer drivers offer it, but not on every system.
- Asking for a name the first time someone comments, so that others know who wrote it (it is in Settings now).
- Organize pages on a PC: a plain click that picks only that page, a frame to pick several, and Paste after copying.
- A panel key (F4) and Save in the menu on a PC, as other readers have them. "Remove hidden data" could list what it removed.
- Enlarging a paragraph moves text below it, but not every picture.
- After Done in Corners or Escape in a comment, one way to take back what was typed or moved, not only the last step.
- Reading a scan again after redacting: search offers it for a page that is all black.
