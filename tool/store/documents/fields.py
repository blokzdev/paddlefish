"""Puts real form fields into signup.pdf, and mends a chapter name. Run print.js first. Needs PyMuPDF."""
import json
from pathlib import Path
import pymupdf

here = Path(__file__).parent
boxes = here / '.fields.json'
pdf = pymupdf.open(stream=(here / 'signup.pdf').read_bytes())
for field in json.loads(boxes.read_text()):
    w = pymupdf.Widget()
    w.field_name = field['name']
    w.rect = pymupdf.Rect(field['box'])
    if field['check']:
        w.field_type = pymupdf.PDF_WIDGET_TYPE_CHECKBOX
        w.field_value = False
    else:
        w.field_type = pymupdf.PDF_WIDGET_TYPE_TEXT
        w.text_fontsize = 12
        w.rect += (4, 0, -4, -2)
    pdf[0].add_widget(w)
pdf.save(here / 'signup.pdf', garbage=3, deflate=True)
boxes.unlink()

# Chromium drops the space where a heading goes on in the next line.
pdf = pymupdf.open(stream=(here / 'guide.pdf').read_bytes())
chapters = pdf.get_toc()
chapters[0][1] = 'A field guide to slow rivers'
pdf.set_toc(chapters)
pdf.save(here / 'guide.pdf', garbage=3, deflate=True)
