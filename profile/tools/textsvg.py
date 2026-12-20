"""Shape text with HarfBuzz and emit it as SVG glyph paths (defs + use), no fonts needed at render."""
import os

import uharfbuzz as hb
from fontTools.ttLib import TTFont
from fontTools.pens.svgPathPen import SVGPathPen
from fontTools.pens.transformPen import TransformPen


class Face:
    def __init__(self, path, key):
        self.key = key
        self.hbfont = hb.Font(hb.Face(hb.Blob.from_file_path(path)))
        self.tt = TTFont(path)
        self.cmap = self.tt.getBestCmap()
        self.gs = self.tt.getGlyphSet()
        self.order = self.tt.getGlyphOrder()
        self.upm = self.tt['head'].unitsPerEm

    def shape(self, text, track=0.0):
        for ch in text:
            if ch != ' ' and ord(ch) not in self.cmap:
                raise ValueError(f'{self.key}: missing glyph {ch!r}')
        buf = hb.Buffer()
        buf.add_str(text)
        buf.guess_segment_properties()
        hb.shape(self.hbfont, buf, {'kern': True, 'liga': True})
        glyphs, x = [], 0
        t = track * self.upm
        for info, pos in zip(buf.glyph_infos, buf.glyph_positions):
            glyphs.append((info.codepoint, x + pos.x_offset, pos.y_offset))
            x += pos.x_advance + t
        return glyphs, (x - t if glyphs else 0)

    def width(self, text, size, track=0.0):
        return self.shape(text, track)[1] * size / self.upm

    def path(self, gid):
        pen = SVGPathPen(self.gs, lambda v: str(round(v)))
        self.gs[self.order[gid]].draw(TransformPen(pen, (1, 0, 0, -1, 0, 0)))
        return pen.getCommands()


def load_faces(fonts_dir):
    """Fustat at the four brand weights, read from the design-system font folder."""
    return {k: Face(os.path.join(fonts_dir, f'Fustat-{w}.ttf'), k)
            for k, w in [('x', 'ExtraBold'), ('b', 'Bold'), ('s', 'SemiBold'), ('m', 'Medium')]}


def fmt(v):
    s = f'{v:.2f}'.rstrip('0').rstrip('.')
    return s if s not in ('-0', '') else '0'


class Doc:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.defs = {}
        self.body = []

    def raw(self, s):
        self.body.append(s)

    def text(self, face, s, x, y, size, fill, opacity=1.0, track=0.0, anchor='start'):
        glyphs, adv = face.shape(s, track)
        sc = size / face.upm
        if anchor == 'end':
            x -= adv * sc
        elif anchor == 'middle':
            x -= adv * sc / 2
        uses = []
        for gid, gx, gy in glyphs:
            d = face.path(gid)
            if not d:
                continue
            gidk = f'{face.key}{gid}'
            self.defs.setdefault(gidk, d)
            ya = f' y="{-gy}"' if gy else ''
            uses.append(f'<use xlink:href="#{gidk}" x="{round(gx)}"{ya}/>')
        op = f' fill-opacity="{fmt(opacity)}"' if opacity < 1 else ''
        self.body.append(
            f'<g fill="{fill}"{op} transform="translate({fmt(x)} {fmt(y)}) scale({sc:.5f})">' + ''.join(uses) + '</g>')
        return adv * sc

    def svg(self, title):
        defs = ''.join(f'<path id="{k}" d="{d}"/>' for k, d in self.defs.items())
        return (f'<svg xmlns="http://www.w3.org/2000/svg" xmlns:xlink="http://www.w3.org/1999/xlink" '
                f'width="{self.w}" height="{self.h}" viewBox="0 0 {self.w} {self.h}" role="img">'
                f'<title>{title}</title><defs>{defs}</defs>' + ''.join(self.body) + '</svg>\n')


def wrap(face, s, size, maxw, track=0.0):
    words, lines, cur = s.split(' '), [], ''
    for w in words:
        trial = (cur + ' ' + w).strip()
        if face.width(trial, size, track) <= maxw or not cur:
            cur = trial
        else:
            lines.append(cur)
            cur = w
    if cur:
        lines.append(cur)
    return lines
