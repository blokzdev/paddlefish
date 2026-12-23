"""Builds the PDFs used by the tests. Needs: pip install reportlab pypdf pillow fonttools."""
import io, os
from reportlab.pdfgen import canvas
from reportlab.lib.pagesizes import letter
from reportlab.lib.utils import ImageReader
from reportlab.lib.colors import HexColor
from PIL import Image, ImageDraw
from pypdf import PdfReader, PdfWriter
from pypdf.generic import ArrayObject, DictionaryObject, NameObject, RectangleObject, TextStringObject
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

def claim():
    """An expense claim: dates, limits, sums that feed each other, two fields laid out back to front, and a second copy."""
    path = os.path.join(out, 'claim.pdf'); c = canvas.Canvas(path, pagesize=letter); f = c.acroForm
    c.setFont('Helvetica-Bold', 18); c.drawString(72, 720, 'Expense claim'); c.setFont('Helvetica', 11)
    def field(label, name, x, y, w, **k):
        c.drawString(x, y + 26, label)
        f.textfield(name=name, tooltip=label, x=x, y=y, width=w, height=20, borderStyle='solid', borderWidth=1, fontSize=11, **k)
    field('Claimant', 'who', 72, 650, 300, fieldFlags='required')
    field('Return date (dd/mm/yyyy)', 'back', 240, 600, 132); field('Travel date', 'out', 72, 600, 132)
    field('Staff number', 'staff', 72, 550, 132, maxlen=6); field('Phone', 'phone', 240, 550, 132)
    for i, label in enumerate(['Train', 'Hotel', 'Meals']): field(label, f'cost.{i + 1}', 72, 490 - i * 50, 132)
    field('Subtotal', 'subtotal', 72, 340, 132, fieldFlags='readOnly'); field('Paid in advance', 'advance', 240, 340, 132)
    field('Total', 'total', 72, 290, 132, fieldFlags='readOnly'); field('Claimant', 'who', 72, 200, 300)
    c.drawString(72, 246, 'Paid by'); c.setFont('Helvetica', 10)
    for i, v in enumerate(['card', 'cash']): f.radio(name='paid', value=v, x=130 + i * 80, y=242, size=16, borderWidth=1); c.drawString(150 + i * 80, 246, v.title())
    field('Signature of claimant', 'signed', 72, 140, 300)
    c.showPage(); c.setFont('Helvetica-Bold', 18); c.drawString(72, 720, 'Copy for the claimant'); c.setFont('Helvetica', 11)
    field('Claimant', 'who', 72, 650, 300); field('Total', 'total', 72, 600, 132, fieldFlags='readOnly')
    c.save()
    w = PdfWriter(clone_from=path); number = 'AFNumber_%s(2, 0, 0, 0, "", true);'
    scripts = {
        'out': {'/K': 'AFDate_KeystrokeEx("mmm d, yyyy");', '/F': 'AFDate_FormatEx("mmm d, yyyy");'},
        'subtotal': {'/F': number % 'Format', '/C': 'AFSimple_Calculate("SUM", new Array ("cost"));'},
        'total': {'/F': number % 'Format', '/C': 'AFSimple_Calculate("SUM", new Array ("subtotal", "advance"));'},
    }
    def act(js): return DictionaryObject({NameObject('/S'): NameObject('/JavaScript'), NameObject('/JS'): TextStringObject(js)})
    for a in w.pages[0]['/Annots']:
        a = a.get_object()
        if js := scripts.get(a.get('/T')): a[NameObject('/AA')] = DictionaryObject({NameObject(k): act(v) for k, v in js.items()})
    # What has one name is one field, shown in several places.
    fields = w._root_object['/AcroForm']['/Fields']
    for name in ('who', 'total'):
        shown = [a for page in w.pages for a in page['/Annots'] if a.get_object().get('/T') == name]
        whole = DictionaryObject({NameObject(k): shown[0].get_object()[k] for k in ('/T', '/TU', '/FT', '/Ff', '/AA', '/DA') if k in shown[0].get_object()})
        whole[NameObject('/Kids')] = ArrayObject(shown); at = w._add_object(whole); fields.append(at)
        for a in shown:
            for k in ('/T', '/TU', '/FT', '/Ff', '/AA'): a.get_object().pop(k, None)
            a.get_object()[NameObject('/Parent')] = at; fields.remove(a)
    w.write(path)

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

def secrets():
    """One secret, "Otterbein 4471", hidden in every way a PDF can hide something."""
    from pypdf.generic import (DecodedStreamObject, DictionaryObject, NameObject, NumberObject, TextStringObject)
    path = os.path.join(out, 'secrets.pdf'); S = 'Otterbein 4471'
    c = canvas.Canvas(path, pagesize=letter)
    c.setTitle('File on ' + S); c.setAuthor(S); c.setSubject('x')
    # 1: plain, embedded and adjusted text, fake bold, an email link, a photo.
    c.bookmarkPage('a'); c.addOutlineEntry('Notes on ' + S, 'a')
    c.setFont('Helvetica', 12); c.drawString(72, 700, f'Patient {S} arrived on Monday morning.')
    c.setFont('Noto', 12); c.drawString(72, 670, f'Pa\u0165ient {S} \u2013 na\u00efve caf\u00e9.')
    t = c.beginText(72, 640); t.setFont('Helvetica', 12); t.setCharSpace(1.5); t.setWordSpace(4); t.textOut(f'Spaced {S} out wide.'); c.drawText(t)
    c.setFont('Helvetica', 12)
    for dx in (0, 0.3): c.drawString(72 + dx, 610, f'Bold {S} twice.')
    c.drawString(72, 580, 'Write to them'); c.linkURL(f'mailto:{S.replace(" ", "")}@example.com', (72, 576, 150, 592))
    photo = Image.new('RGB', (600, 300), '#c9b48a'); d = ImageDraw.Draw(photo)
    from PIL import ImageFont
    ft = ImageFont.truetype(os.path.join(root, 'assets/fonts/NotoSerif-Regular.ttf'), 40); d.text((40, 40), S, font=ft, fill='black'); d.text((40, 200), 'Keep this', font=ft, fill='black')
    buf = io.BytesIO(); photo.save(buf, 'JPEG', quality=90); buf.seek(0); c.drawImage(ImageReader(buf), 72, 380, 300, 150)
    c.showPage()
    # 2, turned: text over a panel that must stay, and a word drawn as outlines.
    c.setFillColor(HexColor('#dfe6e6')); c.rect(60, 560, 480, 180, fill=1, stroke=0); c.setFillColor(HexColor('#000000'))
    c.setFont('Helvetica', 14); c.drawString(72, 700, f'Panel {S} stays readable.')
    from fontTools.ttLib import TTFont as Glyphs
    f = Glyphs(os.path.join(root, 'assets/fonts/NotoSerif-Regular.ttf')); gs = f.getGlyphSet(); cmap = f.getBestCmap(); k = 24 / 1000
    c.saveState(); c.translate(72, 640); c.scale(k, k); path_ = c.beginPath(); x = 0
    from fontTools.pens.basePen import BasePen
    class Out(BasePen):
        def __init__(self, dx): super().__init__(gs); self.dx = dx
        def _moveTo(self, p): path_.moveTo(p[0] + self.dx, p[1])
        def _lineTo(self, p): path_.lineTo(p[0] + self.dx, p[1])
        def _curveToOne(self, a, b, q): path_.curveTo(a[0] + self.dx, a[1], b[0] + self.dx, b[1], q[0] + self.dx, q[1])
        def _closePath(self): path_.close()
    for ch in 'Drawn 4471 end':
        g = cmap[ord(ch)]; gs[g].draw(Out(x)); x += gs[g].width
    c.drawPath(path_, fill=1, stroke=0); c.restoreState(); c.showPage()
    # 3: a scan with invisible text over it.
    im = Image.new('L', (1224, 1584), 250); d = ImageDraw.Draw(im); d.text((144, 150), f'Scan {S} done', font=ft, fill=20); d.text((144, 300), 'Second line', font=ft, fill=20)
    buf = io.BytesIO(); im.save(buf, 'JPEG', quality=90); buf.seek(0); c.drawImage(ImageReader(buf), 0, 0, 612, 792)
    t = c.beginText(72, 700); t.setFont('Helvetica', 20); t.setTextRenderMode(3); t.textOut(f'Scan {S} done'); c.drawText(t)
    t = c.beginText(72, 625); t.setFont('Helvetica', 20); t.setTextRenderMode(3); t.textOut('Second line'); c.drawText(t); c.showPage()
    # 4: text inside a nested drawing.
    c.beginForm('nested'); c.setFont('Helvetica', 12); c.drawString(0, 0, f'Nested {S} here.'); c.endForm()
    c.saveState(); c.translate(72, 700); c.doForm('nested'); c.restoreState(); c.setFont('Helvetica', 12); c.drawString(72, 660, 'Plain line.'); c.showPage()
    # 5: nothing marked here, but the name comes up again.
    c.setFont('Helvetica', 12); c.drawString(72, 700, f'{S} came back.'); c.save()
    r = PdfReader(path); w = PdfWriter(clone_from=r); w.pages[1].rotate(90)
    # Spoken text and tags on page 1.
    p = w.pages[0]; body = p.get_contents().get_data().replace(b'BT', f'/Span <</ActualText ({S})>> BDC BT'.encode(), 1).replace(b'ET', b'ET EMC', 1)
    s = DecodedStreamObject(); s.set_data(body); p[NameObject('/Contents')] = w._add_object(s)
    tag = DictionaryObject({NameObject('/Type'): NameObject('/StructElem'), NameObject('/S'): NameObject('/Figure'), NameObject('/Pg'): p.indirect_reference, NameObject('/Alt'): TextStringObject('Photo of ' + S), NameObject('/K'): NumberObject(0)})
    tree = DictionaryObject({NameObject('/Type'): NameObject('/StructTreeRoot'), NameObject('/K'): ArrayObject([w._add_object(tag)])})
    w._root_object[NameObject('/StructTreeRoot')] = w._add_object(tree)
    x = DecodedStreamObject(); x.set_data(f'<x>{S}</x>'.encode()); x[NameObject('/Type')] = NameObject('/Metadata'); x[NameObject('/Subtype')] = NameObject('/XML')
    w._root_object[NameObject('/Metadata')] = w._add_object(x)
    w.add_attachment('notes.txt', S.encode()); w.write(path)

def rich():
    """Everything that is easily lost when a page is written anew: spacing, a gradient, a clip, a see-through photo."""
    from reportlab.lib.colors import red, blue
    c = canvas.Canvas(os.path.join(out, 'rich.pdf'), pagesize=letter)
    t = c.beginText(72, 700); t.setFont('Helvetica', 14); t.setCharSpace(2.5); t.setWordSpace(4); t.setHorizScale(90)
    t.textOut('Patient '); t.textOut('Otterbein 4471'); t.textOut(' was here'); t.moveCursor(0, 24); t.textOut('Second spaced line'); c.drawText(t)
    c.saveState(); p = c.beginPath(); p.circle(200, 560, 60); c.clipPath(p, stroke=0); c.linearGradient(120, 500, 280, 620, (red, blue)); c.restoreState()
    c.setMiterLimit(2); c.setLineWidth(8); p = c.beginPath(); p.moveTo(320, 520); p.lineTo(360, 610); p.lineTo(400, 520); c.drawPath(p)
    soft = Image.effect_noise((900, 600), 60).convert('RGBA'); soft.putalpha(Image.linear_gradient('L').resize((900, 600)))
    c.drawImage(ImageReader(soft), 72, 260, 240, 160, mask='auto')
    photo = Image.effect_noise((900, 600), 60).convert('RGB'); buf = io.BytesIO(); photo.save(buf, 'JPEG', quality=95); buf.seek(0)
    c.drawImage(ImageReader(buf), 330, 260, 210, 140); c.save()

def news():
    """Page 1 has two columns, a photo with a caption, a link and a list. Page 2 has a table of prices."""
    from reportlab.lib import colors
    from reportlab.lib.styles import ParagraphStyle
    from reportlab.platypus import BaseDocTemplate, Frame, Image as Photo, NextPageTemplate, PageBreak, PageTemplate, Paragraph, Table
    photo = Image.new('RGB', (900, 500), '#7fa9b8'); d = ImageDraw.Draw(photo); d.rectangle((0, 320, 900, 500), fill='#24606e'); d.polygon([(400, 330), (460, 90), (520, 330)], fill='#f6f0e4')
    buf = io.BytesIO(); photo.save(buf, 'JPEG', quality=88); buf.seek(0)
    def head(c, _):
        c.setFillColorRGB(.06, .3, .36); c.rect(0, 680, 612, 112, fill=1, stroke=0); c.setFillColorRGB(1, 1, 1)
        c.setFont('Times-BoldItalic', 34); c.drawString(54, 718, 'Harbor News'); c.setFont('Helvetica', 11); c.drawRightString(558, 718, 'Issue 12, Autumn 2026')
        c.setFillColorRGB(.4, .4, .4); c.setFont('Helvetica', 9); c.drawCentredString(306, 36, 'Page 1')
    b = ParagraphStyle('b', fontName='Times-Roman', fontSize=11, leading=14.5, alignment=4, spaceAfter=7)
    h = ParagraphStyle('h', fontName='Helvetica-Bold', fontSize=14, leading=18, spaceBefore=6, spaceAfter=4, textColor=colors.HexColor('#0f4d5c'))
    crane = 'The old crane at the north pier will be taken down in November. The city council agreed on it last week, after two years of talks. Its parts will be sold, and the money goes to the new playground beside the lighthouse. Neighbors who want a piece of it can write to the harbor office until October 15.'
    boats = 'On a clear morning in September, eleven boats set out for the island and came back with more fish than anyone had room for. The club thanks everyone who helped to clean the nets afterwards, and apologizes to the people of Alder Street for the smell.'
    P = Paragraph
    first = [P('The crane goes', h), P(crane, b), P(f'<a href="https://example.com/fish">{boats}</a>', b), Photo(buf, 235, 130), P('Photo: M. Kessler', ParagraphStyle('c', fontName='Helvetica-Oblique', fontSize=8.5, leading=12, spaceAfter=8)), P('Eleven boats', h), P(crane, b), P(boats, b), P(crane, b), P('Dates', h),
             P('October 3: Open day at the lighthouse<br/>October 15: Last day for crane parts<br/>November 7: Club dinner, 7 pm', b), P('Club dinner', h), P(boats, b)]
    rows = [('Work', 'Time', 'Price'), ('Oil change', '30 min', '$49.00'), ('Brake pads, front', '1 h', '$189.00'), ('Brake pads, rear', '1 h', '$179.00'), ('Windshield', '2 h', '$320.00'), ('Small dent', '45 min', '$95.00'), ('Battery', '20 min', '$139.00')]
    t = Table(rows, colWidths=[270, 100, 90]); t.setStyle([('FONTSIZE', (0, 0), (-1, -1), 11), ('GRID', (0, 0), (-1, -1), .4, colors.grey), ('ALIGN', (2, 0), (2, -1), 'RIGHT')])
    doc = BaseDocTemplate(os.path.join(out, 'news.pdf'), pagesize=letter)
    doc.addPageTemplates([PageTemplate('news', [Frame(54, 60, 245, 600, id='a'), Frame(313, 60, 245, 600, id='b')], onPage=head), PageTemplate('prices', [Frame(72, 72, 468, 648)])])
    doc.build([NextPageTemplate('prices'), *first, PageBreak(), P('Harbor Body Works', h), t, P('Work that costs more than $300 is paid half in advance. Please call before you come, so that we have time for you.', b)])

os.makedirs(out, exist_ok=True); rich(); report(); form(); claim(); odd(); scan(); secrets(); news()
