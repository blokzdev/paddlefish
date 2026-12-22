"""Builds the PDFs used by the tests. Needs: pip install reportlab pypdf pillow."""
import io, os
from reportlab.pdfgen import canvas
from reportlab.lib.pagesizes import letter
from reportlab.lib.utils import ImageReader
from reportlab.lib.colors import HexColor
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter
from pypdf.generic import RectangleObject
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont

root = os.path.join(os.path.dirname(__file__), '..')
out = os.path.join(root, 'test', 'fixtures')
pdfmetrics.registerFont(TTFont('Noto', os.path.join(root, 'assets/fonts/NotoSans-Regular.ttf')))
PARA = ('The river was low that autumn, and the survey crew could walk most of the gravel bars without '
        'getting their boots wet. They logged each net position twice, once by hand and once on the tablet.')

def wrap(c, text, x, y, width, font='Helvetica', size=11, lead=16):
    c.setFont(font, size); line = ''
    for w in text.split():
        if c.stringWidth(line + ' ' + w, font, size) > width:
            c.drawString(x, y, line); y -= lead; line = w
        else: line = (line + ' ' + w).strip()
    c.drawString(x, y, line); return y - lead

def report():
    c = canvas.Canvas(os.path.join(out, 'report.pdf'), pagesize=letter)
    c.setTitle('River survey report'); c.setAuthor('Field team')
    photo = Image.new('RGB', (600, 360), '#3f7d8c'); d = ImageDraw.Draw(photo)
    d.rectangle((0, 220, 600, 360), fill='#c9b48a'); d.ellipse((420, 40, 520, 140), fill='#ffd27a')
    d.text((20, 20), 'SECRET IN PHOTO', fill='white')
    buf = io.BytesIO(); photo.save(buf, 'JPEG', quality=88); buf.seek(0)
    for n in range(1, 9):
        c.bookmarkPage(f'p{n}'); c.addOutlineEntry(f'Chapter {n}', f'p{n}', 0 if n % 2 else 1)
        c.setFont('Helvetica-Bold', 22); c.drawString(72, 700, f'Chapter {n}: Survey notes')
        y = 660
        for _ in range(3): y = wrap(c, PARA, 72, y, 468) - 10
        if n == 1:
            y = wrap(c, 'Contact Maya Lindqvist at maya.lindqvist@example.com or (415) 555-0132.', 72, y, 468)
            y = wrap(c, 'Employee SSN 536-90-4399, card 4111 1111 1111 1111, born 04/12/1986.', 72, y, 468, 'Noto', 11)
            c.linkURL('https://example.com', (72, y, 200, y + 14)); c.setFillColor(HexColor('#0a5a8a'))
            c.drawString(72, y + 3, 'Read more online'); c.setFillColor(HexColor('#000000'))
            c.drawImage(ImageReader(buf), 72, y - 200, 300, 180)
        c.setFont('Helvetica', 9); c.drawRightString(540, 40, str(n)); c.showPage()
    c.save()

def form():
    c = canvas.Canvas(os.path.join(out, 'form.pdf'), pagesize=letter)
    c.setFont('Helvetica-Bold', 18); c.drawString(72, 720, 'Volunteer sign-up'); f = c.acroForm; c.setFont('Helvetica', 11)
    for i, (label, name) in enumerate([('Full name', 'name'), ('Email', 'email')]):
        y = 670 - i * 40; c.drawString(72, y + 6, label)
        f.textfield(name=name, tooltip=label, x=180, y=y, width=260, height=22, borderStyle='solid', borderWidth=1, fontSize=11)
    c.drawString(72, 596, 'Notes'); f.textfield(name='notes', x=180, y=540, width=260, height=64, fieldFlags='multiline', borderWidth=1, fontSize=11)
    c.drawString(72, 506, 'Newsletter'); f.checkbox(name='news', x=180, y=500, size=18, borderWidth=1)
    c.drawString(72, 466, 'Shift')
    for i, v in enumerate(['morning', 'evening']):
        f.radio(name='shift', value=v, x=180 + i * 110, y=460, size=18, borderWidth=1); c.drawString(204 + i * 110, 466, v.title())
    c.drawString(72, 426, 'Region'); f.choice(name='region', value='North', options=['North', 'South', 'East', 'West'], x=180, y=420, width=140, height=22, borderWidth=1)
    c.drawString(72, 340, 'Signature'); c.line(180, 336, 440, 336); c.save()

def odd():
    """Rotated pages, an off-origin crop box and mixed sizes."""
    r = PdfReader(os.path.join(out, 'report.pdf')); w = PdfWriter()
    for i, angle in enumerate([0, 90, 180, 270]):
        p = w.add_page(r.pages[i])
        if angle: p.rotate(angle)
    p = w.add_page(r.pages[4]); p.cropbox = RectangleObject((50, 300, 562, 742)); p.mediabox = RectangleObject((0, 0, 612, 792))
    w.write(os.path.join(out, 'odd.pdf'))
    e = PdfWriter(clone_from=os.path.join(out, 'form.pdf')); e.encrypt('river', algorithm='AES-256'); e.write(os.path.join(out, 'locked.pdf'))

def scan():
    im = Image.new('L', (1240, 1600), 248); d = ImageDraw.Draw(im)
    from PIL import ImageFont
    ft = ImageFont.truetype(os.path.join(root, 'assets/fonts/NotoSerif-Regular.ttf'), 40)
    for i, t in enumerate(['Invoice 2041', 'Riverside Boat Repair', 'Hull patch and repaint', 'Total due: $1,240.00']): d.text((140, 180 + i * 90), t, font=ft, fill=30)
    im.save(os.path.join(out, 'scan.pdf'), resolution=150)

os.makedirs(out, exist_ok=True); report(); form(); odd(); scan()
