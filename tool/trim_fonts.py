"""Trims the document fonts to the scripts we use them for. Needs: pip install fonttools.

    python tool/trim_fonts.py <folder with the full Arimo, Tinos and Cousine files>

They match the letter widths of Arial, Times New Roman and Courier New, which is what makes changed text fit where the old
text was. Layout tables go too: we place letters one by one, and the preview should look like the result.
"""
import os, sys
from fontTools import subset

out = os.path.join(os.path.dirname(__file__), '..', 'assets', 'fonts')
styles = {'400Regular': 'Regular', '400Regular_Italic': 'Italic', '700Bold': 'Bold', '700Bold_Italic': 'BoldItalic'}
keep = [*range(0x20, 0x250), *range(0x2C6, 0x2DE), *range(0x370, 0x530), *range(0x1E00, 0x1F00), *range(0x2010, 0x2028),
        *range(0x202F, 0x205F), *range(0x2070, 0x20C1), *range(0x2100, 0x2200), 0x2202, 0x2206, 0x220F, 0x2211, 0x2212,
        0x221A, 0x221E, 0x222B, 0x2248, 0x2260, 0x2264, 0x2265, 0x25A0, 0x25A1, 0x25CA, 0x25CB, 0x25CF, 0xFB01, 0xFB02]
for folder, _, files in os.walk(sys.argv[1]):
    for name in files:
        family, _, style = name.removesuffix('.ttf').partition('_')
        if family not in ('Arimo', 'Tinos', 'Cousine') or style not in styles: continue
        options = subset.Options(hinting=False, layout_features=[], name_IDs=['*'], notdef_outline=True)
        font = subset.load_font(os.path.join(folder, name), options)
        cut = subset.Subsetter(options); cut.populate(unicodes=keep); cut.subset(font)
        subset.save_font(font, os.path.join(out, f'{family}-{styles[style]}.ttf'), options)
