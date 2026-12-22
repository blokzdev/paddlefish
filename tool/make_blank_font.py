"""Prints the font behind the unseen words on scanned pages: plain blocks as wide as thin, common and wide letters.

It is only ever used unseen, but it needs shapes: readers take the size of a selection from them.

Needs fontTools. Paste the output into lib/engine/read_engine.dart, where the same widths are listed.
"""

import base64
import io

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

WIDTHS = {".notdef": 280, "common": 560, "capital": 720, "wide": 900}


def block(width):
    pen = TTGlyphPen(None)
    pen.moveTo((0, 0))
    for corner in ((0, 1000), (width, 1000), (width, 0)):
        pen.lineTo(corner)
    pen.closePath()
    return pen.glyph()


font = FontBuilder(1000, isTTF=True)
font.setupGlyphOrder(list(WIDTHS))
font.setupCharacterMap({})
font.setupGlyf({name: block(width) for name, width in WIDTHS.items()})
font.setupHorizontalMetrics({name: (width, 0) for name, width in WIDTHS.items()})
font.setupHorizontalHeader(ascent=1000, descent=0)
font.setupNameTable({"familyName": "Unseen", "styleName": "Regular", "psName": "Unseen"})
font.setupOS2(sTypoAscender=1000, sTypoDescender=0, usWinAscent=1000, usWinDescent=0)
font.setupPost(keepGlyphNames=False)
font.font["head"].created = font.font["head"].modified = 0
font.font.recalcTimestamp = False
out = io.BytesIO()
font.save(out)
print(base64.b64encode(out.getvalue()).decode())
