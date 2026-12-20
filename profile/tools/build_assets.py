"""Build every SVG in profile/assets and copy the official logos beside them.

All type is Fustat converted to glyph paths, so GitHub needs no font. No SVG carries a script, a style block,
a <text> node or an external reference: the hero watermark is the official icon as a base64 data URI.

    python profile/tools/build_assets.py --fonts <design-system>/assets/fonts --logos <design-system>/assets/logos-official

Needs uharfbuzz, fonttools and Pillow. Any copy change on a card or the hero means running this again.
"""
import argparse
import base64
import io
import os
import shutil

from PIL import Image

from textsvg import Doc, fmt, load_faces, wrap

ap = argparse.ArgumentParser()
ap.add_argument('--fonts', required=True, help='folder holding Fustat-*.ttf')
ap.add_argument('--logos', required=True, help='folder holding the official cuesoft-*.png logos')
ap.add_argument('--out', default=os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'assets'))
args = ap.parse_args()
OUT = os.path.abspath(args.out) + os.sep
LOGOS = os.path.abspath(args.logos) + os.sep
os.makedirs(OUT, exist_ok=True)

F = load_faces(args.fonts)
EXTRABOLD, BOLD, SEMIBOLD, MEDIUM = F['x'], F['b'], F['s'], F['m']

BLUE, LIME, WHITE, BLACK = '#325EA6', '#BFFF72', '#FFFFFF', '#000000'

# Every grey is black or white at an opacity. Card fields are near-transparent so GitHub's page colour shows.
THEMES = {
    'light': dict(ink=BLACK, field=0.03, line=0.12, body=0.72, sig=0.90),
    'dark': dict(ink=WHITE, field=0.04, line=0.20, body=0.78, sig=0.90),
}

# GitHub's org README column is 846 CSS px. Sibling images are split by one space (about 4 px), so:
#   two-up   2 x 419 + 4     = 842
#   three-up 3 x 277 + 2 x 4 = 839
# Masters are drawn at twice the shown size, so rx 8 and rx 6 render at 4 and 3.
# Every card shares one type scale, padding and height; only the width changes between two-up and three-up.
TWO_UP, THREE_UP = 419, 277


def write(name, content):
    with open(OUT + name, 'w') as f:
        f.write(content)
    size = os.path.getsize(OUT + name)
    assert size < 60_000, (name, size)


# ------------------------------------------------------------------ official logos, unchanged
for n in ['cuesoft-horizontal-light-trim.png', 'cuesoft-horizontal-white-trim.png',
          'cuesoft-icon-primary.png', 'cuesoft-icon-white.png']:
    shutil.copyfile(LOGOS + n, OUT + n)


def watermark_b64(src, width):
    """The official icon, scaled down only (no recolour, no crop), kept as luminance plus alpha to stay small."""
    im = Image.open(LOGOS + src).convert('RGBA')
    im = im.resize((width, round(width * im.height / im.width)), Image.LANCZOS)
    la = im.convert('LA')
    la.putalpha(im.getchannel('A'))
    buf = io.BytesIO()
    la.save(buf, 'PNG', optimize=True)
    return base64.b64encode(buf.getvalue()).decode(), im.width / im.height


WM_WHITE, WM_RATIO = watermark_b64('cuesoft-icon-white.png', 360)


# ------------------------------------------------------------------ hero: blue in both themes, so one file
def hero():
    """Brand-blue field, the approved two-line headline in white, one 60x3 lime rule, edge-cropped icon at 6%."""
    w, h, x, size = 1600, 500, 112, 104
    lines = ['Train. Prove. Deliver.', 'The AI-native talent pipeline.']
    widest = max(EXTRABOLD.width(ln, size, -0.025) for ln in lines)
    assert x + widest <= w - 96, widest
    d = Doc(w, h)
    d.raw(f'<clipPath id="c"><rect width="{w}" height="{h}" rx="8"/></clipPath><g clip-path="url(#c)">')
    d.raw(f'<rect width="{w}" height="{h}" fill="{BLUE}"/>')
    wm_h = 700
    d.raw(f'<image x="1060" y="-60" width="{round(wm_h * WM_RATIO)}" height="{wm_h}" opacity="0.06" '
          f'xlink:href="data:image/png;base64,{WM_WHITE}"/>')
    lead = round(size * 1.06)
    block = 6 + 44 + round(size * 0.80) + lead  # rule, gap, first cap height, second line
    y = (h - block) // 2
    d.raw(f'<rect x="{x}" y="{y}" width="120" height="6" fill="{LIME}"/>')
    y += 6 + 44 + round(size * 0.80)
    for i, ln in enumerate(lines):
        d.text(EXTRABOLD, ln, x - 4, y + i * lead, size, WHITE, track=-0.025)
    d.raw('</g>')
    write('hero.svg', d.svg(' '.join(lines)))


# ------------------------------------------------------------------ section numerals: blue tile, white figure
def numeral(num):
    """Decoration for a real Markdown heading. Shown at 36 x 30 beside GitHub's own h2 text."""
    d = Doc(72, 60)
    d.raw(f'<rect width="72" height="60" rx="6" fill="{BLUE}"/>')
    d.text(EXTRABOLD, num, 36, 42, 32, WHITE, track=-0.01, anchor='middle')
    write(f'num-{num}.svg', d.svg(num))


# ------------------------------------------------------------------ cards
PAD = 40
CHIP, NAME, BODY, DOMAIN = 24, 56, 30, 26  # master px; shown at half
MAX_LINES = 3
CARD_HEIGHTS = set()


def card(slug, shown_width, chip, name, line, domain):
    assert shown_width in (TWO_UP, THREE_UP), slug
    width = shown_width * 2
    maxw = width - 2 * PAD
    lines = wrap(MEDIUM, line, BODY, maxw)
    while len(lines) > 1 and len(wrap(MEDIUM, line, BODY, maxw - 4)) == len(lines):
        maxw -= 4  # balance the rag
    lines = wrap(MEDIUM, line, BODY, maxw)
    assert len(lines) <= MAX_LINES, (slug, lines)
    assert EXTRABOLD.width(name, NAME, -0.02) <= width - 2 * PAD, slug
    lead = round(BODY * 1.31)
    chip_h = CHIP + 20
    name_y = PAD + chip_h + 28 + round(NAME * 0.78)
    body_y = name_y + round(NAME * 0.30) + round(BODY * 1.05)
    dom_y = body_y + (MAX_LINES - 1) * lead + round(BODY * 0.5) + 48
    height = dom_y + PAD - 4
    CARD_HEIGHTS.add(height)
    assert len(CARD_HEIGHTS) == 1, (slug, CARD_HEIGHTS)
    for t, th in THEMES.items():
        ink = th['ink']
        d = Doc(width, height)
        d.raw(f'<rect x="1" y="1" width="{width - 2}" height="{height - 2}" rx="8" fill="{ink}" '
              f'fill-opacity="{fmt(th["field"])}" stroke="{ink}" stroke-opacity="{fmt(th["line"])}" stroke-width="2"/>')
        cw = SEMIBOLD.width(chip, CHIP, 0.08) + 32
        d.raw(f'<rect x="{PAD}" y="{PAD}" width="{fmt(cw)}" height="{chip_h}" rx="6" fill="{BLUE}"/>')
        d.text(SEMIBOLD, chip, PAD + 16, PAD + round(chip_h * 0.70), CHIP, WHITE, track=0.08)
        d.text(EXTRABOLD, name, PAD - 2, name_y, NAME, ink, track=-0.02)
        for i, ln in enumerate(lines):
            d.text(MEDIUM, ln, PAD, body_y + i * lead, BODY, ink, th['body'])
        d.text(BOLD, domain + ' →', PAD, dom_y, DOMAIN, ink, th['sig'], track=0.02)
        write(f'card-{slug}-{t}.svg', d.svg(f'{name}. {line} {domain}'))


# Divisions and products: three-up.
THREE = [
    ('cueta', '01 · TRAIN', 'CueTA™', 'Learn AI from the people who build it.', 'cueta.cuesoft.io'),
    ('cuelabs', '02 · PROVE', 'CueLABS™', 'Ship real software before you graduate.', 'cuelabs.cuesoft.io'),
    ('cuehire', '03 · DELIVER', 'CueHIRE™', 'Engineers whose work you can check before you talk to us.',
     'cuehire.cuesoft.io'),
    ('cueprise', 'ERP', 'Cueprise™', 'Your whole business, run from one place.', 'cueprise.cuesoft.io'),
    ('cuelearn', 'EDUCATION', 'Cuelearn™', 'Teach with AI, and give every learner a path.', 'cuelearn.cuesoft.io'),
    ('storefront', 'WEBSITES', 'Storefront™', 'The side of the business your customers see.', 'storefront.cuesoft.io'),
]
# Open source: two-up.
OSS = [
    ('upstat', 'OPEN SOURCE · MIT', 'Upstat', 'All your telemetry in one open platform.', 'upstat.cuesoft.io'),
    ('expendit', 'OPEN SOURCE · MIT', 'Expendit', 'See every naira and file every tax.', 'expendit.cuesoft.io'),
    ('apparule', 'OPEN SOURCE · MIT', 'Apparule', 'Two photos, and clothes that fit.', 'apparule.cuesoft.io'),
    ('consoless', 'EARLY STAGE · MIT', 'Consoless', 'An open-source platform for making games by chatting.',
     'consoless.cuesoft.io'),
]

hero()
for n in ['01', '02', '03', '04', '05']:
    numeral(n)
for s, chip, n, ln, dom in THREE:
    card(s, THREE_UP, chip, n, ln, dom)
for s, chip, n, ln, dom in OSS:
    card(s, TWO_UP, chip, n, ln, dom)

for f in sorted(os.listdir(OUT)):
    print(f'{os.path.getsize(OUT + f):>7}  {f}')
