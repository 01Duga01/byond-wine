#!/usr/bin/env python3
"""bdf2fnt.py IN.bdf OUT.fnt PT [FACE]

Собирает из BDF растровый Windows .fnt (FNT 2.0) в cp1251, символы 0x20-0xFF.
У Small Fonts в Wine только 7pt, а MS Serif нет совсем, поэтому делаем свои
из X11 misc-fixed. FACE по умолчанию "Small Fonts".
"""
import struct
import sys

FIRST, LAST = 0x20, 0xFF
DEFAULT = 0x80     # dfDefaultChar для кодов вне 0x20-0xFF
HDR = 0x76         # размер заголовка FNT 2.0
DPI = 96
CHARSET = 204      # RUSSIAN_CHARSET
PITCH = 0x20       # FF_SWISS, бит 0 сброшен = фиксированная ширина
COPYRIGHT = b"misc-fixed (public domain), cp1251 strike"


class Glyph:
    def __init__(self, dwidth, w, h, xoff, yoff, rows):
        self.dwidth = dwidth
        self.w, self.h, self.xoff, self.yoff = w, h, xoff, yoff
        self.rows = rows  # [[0|1] * w] * h


def read_bdf(path):
    """-> (ascent, descent, {код Unicode: Glyph})"""
    lines = open(path, encoding="latin-1").read().splitlines()
    ascent = descent = 0
    glyphs = {}
    it = iter(lines)
    for line in it:
        t = line.split()
        if not t:
            continue
        if t[0] == "FONT_ASCENT":
            ascent = int(t[1])
        elif t[0] == "FONT_DESCENT":
            descent = int(t[1])
        elif t[0] == "STARTCHAR":
            enc, g = read_char(it)
            if enc is not None:
                glyphs[enc] = g
    return ascent, descent, glyphs


def read_char(it):
    enc = dwidth = bbx = None
    for line in it:
        t = line.split()
        if not t:
            continue
        if t[0] == "ENCODING":
            enc = int(t[1])
        elif t[0] == "DWIDTH":
            dwidth = int(t[1])
        elif t[0] == "BBX":
            bbx = [int(x) for x in t[1:5]]
        elif t[0] == "BITMAP":
            break
    w, h, xoff, yoff = bbx
    nbits = (w + 7) // 8 * 8
    rows = []
    for line in it:
        if line.strip() == "ENDCHAR":
            break
        r = int(line, 16)
        rows.append([(r >> (nbits - 1 - x)) & 1 for x in range(w)])
    return enc, Glyph(dwidth, w, h, xoff, yoff, rows)


def cp1251_glyphs(glyphs):
    # чего нет в cp1251 или в шрифте, рисуем как '?', а если нет и его, то пустым
    fallback = glyphs.get(ord("?")) or Glyph(max(g.dwidth for g in glyphs.values()), 0, 0, 0, 0, [])
    out = []
    for c in range(FIRST, LAST + 1):
        try:
            u = ord(bytes([c]).decode("cp1251"))
        except UnicodeDecodeError:
            u = None
        out.append(glyphs.get(u, fallback))
    return out


def cell(g, ascent, height):
    """Глиф в ячейке dwidth x height, базовая линия на ascent."""
    grid = [[0] * g.dwidth for _ in range(height)]
    top = ascent - (g.yoff + g.h)
    for y in range(g.h):
        for x in range(g.w):
            if g.rows[y][x] and 0 <= top + y < height and 0 <= g.xoff + x < g.dwidth:
                grid[top + y][g.xoff + x] = 1
    return grid


def pack_bits(grid, width):
    # FNT хранит глиф столбцами по 8 пикселей, в каждом столбце строки сверху вниз
    out = bytearray()
    for col in range((width + 7) // 8):
        for row in grid:
            v = 0
            for b in range(8):
                x = col * 8 + b
                if x < width and row[x]:
                    v |= 0x80 >> b
            out.append(v)
    return bytes(out)


def build(ascent, descent, chars, points, face):
    height = ascent + descent
    width = max(g.dwidth for g in chars)
    leading = height - round(points * DPI / 72)

    # после последнего символа обязателен ещё один, "запасной"
    table = HDR + 4 * (len(chars) + 1)
    bits = bytearray()
    entries = []
    for g in chars + [chars[0]]:
        entries.append(struct.pack("<HH", g.dwidth, table + len(bits)))
        bits += pack_bits(cell(g, ascent, height), g.dwidth)
    face_off = table + len(bits)
    name = face.encode("ascii") + b"\0"
    size = face_off + len(name)
    if size >= 0x10000:
        sys.exit("FNT 2.0 не больше 64 КБ, а получилось %d" % size)

    h = bytearray(HDR)
    struct.pack_into("<HI", h, 0x00, 0x200, size)                     # dfVersion, dfSize
    h[0x06:0x42] = COPYRIGHT.ljust(60, b"\0")
    struct.pack_into("<HHHHHHH", h, 0x42, 0, points, DPI, DPI,        # dfType .. dfVertRes, dfHorizRes
                     ascent, leading, 0)                              # dfAscent, dfInternalLeading, dfExternalLeading
    struct.pack_into("<BBBHBHH", h, 0x50, 0, 0, 0, 400, CHARSET,      # italic, underline, strikeout, weight
                     width, height)                                   # dfPixWidth, dfPixHeight
    struct.pack_into("<BHH", h, 0x5A, PITCH, width, width)            # dfAvgWidth, dfMaxWidth
    struct.pack_into("<BBBB", h, 0x5F, FIRST, LAST, DEFAULT - FIRST, 0x20 - FIRST)
    struct.pack_into("<HIIII", h, 0x63, 0, 0, face_off, 0, table)     # dfFace, dfBitsOffset
    return bytes(h) + b"".join(entries) + bytes(bits) + name, height, width, leading


def main(src, dst, points, face):
    ascent, descent, glyphs = read_bdf(src)
    if not glyphs:
        sys.exit("%s: глифов нет" % src)
    data, height, width, leading = build(ascent, descent, cp1251_glyphs(glyphs), points, face)
    open(dst, "wb").write(data)
    print("%s: %s %dpt, высота %d, ascent %d, ширина %d, internal leading %d"
          % (dst, face, points, height, ascent, width, leading))


if __name__ == "__main__":
    if len(sys.argv) not in (4, 5):
        sys.exit(__doc__)
    main(sys.argv[1], sys.argv[2], int(sys.argv[3]), sys.argv[4] if len(sys.argv) == 5 else "Small Fonts")
