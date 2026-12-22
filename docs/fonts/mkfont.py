#!/usr/bin/env python3
# Copyright (C) 2026 Neil Rackett
# SPDX-License-Identifier: GPL-3.0-or-later

import os
import re
import sys

from fontTools.fontBuilder import FontBuilder
from fontTools.pens.ttGlyphPen import TTGlyphPen

DOT = 100
ASCII = range(0x20, 0x7f)
CREATED = 3502915200

SOURCE = 'https://github.com/emutos/emutos/blob/da335d493645ed505a682576fe688654374a5215/bios/fnt_st_6x6.c'
NOTICE = f"""Atari6x6.woff2 is the 6x6 system font of EmuTOS, as a web font.

Copyright (C) 2001-2021 The EmuTOS development team

Changed by Neil Rackett, 22 December 2026: only the ASCII characters were
kept, and they were made into outlines and saved as WOFF2.

It is free software: you can redistribute it and/or modify it under the terms
of the GNU General Public License as published by the Free Software Foundation,
either version 3 of the License, or (at your option) any later version. It is
distributed WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.

Its source is EmuTOS's bios/fnt_st_6x6.c, which is at
{SOURCE}
and mkfont.py, next to this file, which made it from that.

The licence follows.

------------------------------------------------------------------------------

"""


def read_bdf(path):
    glyphs, rows = {}, None
    for line in open(path, encoding='latin-1'):
        key, *values = line.split() or ['']
        if key == 'ENCODING':
            code = int(values[0])
        elif key == 'BBX':
            width, height, left, bottom = map(int, values)
        elif key == 'BITMAP':
            rows = []
        elif key == 'ENDCHAR':
            glyphs[code] = {(left + x, bottom + height - 1 - y)
                            for y, row in enumerate(rows) for x in range(width)
                            if int(row, 16) >> (len(row) * 4 - 1 - x) & 1}
            rows = None
        elif rows is not None:
            rows.append(key)
    return glyphs


def read_emutos(path):
    table = re.search(r'dat_table\[\d+\] =\s*{(.*?)}', open(path, encoding='latin-1').read(), re.S)[1]
    bits = ''.join(f'{int(word, 16):016b}' for word in re.findall(r'0x[0-9A-Fa-f]{4}', table))
    return {code: {(x, 4 - y) for y in range(6) for x in range(6) if bits[(y * 256 + code) * 6 + x] == '1'}
            for code in range(256)}


def outline(dots):
    edges = {}
    for x, y in dots:
        for beside, start, end in (((x - 1, y), (x, y), (x, y + 1)),
                                   ((x, y + 1), (x, y + 1), (x + 1, y + 1)),
                                   ((x + 1, y), (x + 1, y + 1), (x + 1, y)),
                                   ((x, y - 1), (x + 1, y), (x, y))):
            if beside not in dots:
                edges.setdefault(start, []).append(end)
    loops = []
    while edges:
        at = first = min(edges)
        loop, way = [], None
        while True:
            ends = edges[at]
            right = way and (at[0] + way[1], at[1] - way[0])
            end = right if right in ends else ends[0]
            ends.remove(end)
            if not ends:
                del edges[at]
            step = (end[0] - at[0], end[1] - at[1])
            if step != way:
                loop.append(at)
            at, way = end, step
            if at == first:
                break
        loops.append(loop)
    return loops


def make(name, family, glyphs, size, heights, copyright, licence, url):
    width, height, below = size
    drawn = {'.notdef': TTGlyphPen(None).glyph()}
    for code in ASCII:
        pen = TTGlyphPen(None)
        for loop in outline(glyphs[code]):
            points = [(x * DOT, y * DOT) for x, y in loop]
            pen.moveTo(points[0])
            for point in points[1:]:
                pen.lineTo(point)
            pen.closePath()
        drawn[f'u{code:04x}'] = pen.glyph()

    above, below = (height - below) * DOT, below * DOT
    font = FontBuilder(height * DOT)
    font.setupGlyphOrder(list(drawn))
    font.setupCharacterMap({code: f'u{code:04x}' for code in ASCII})
    font.setupGlyf(drawn)
    left = font.font['glyf']
    font.setupHorizontalMetrics({glyph: (width * DOT, getattr(left[glyph], 'xMin', 0)) for glyph in drawn})
    font.setupHorizontalHeader(ascent=above, descent=-below)
    font.setupOS2(sTypoAscender=above, sTypoDescender=-below, sTypoLineGap=0, usWinAscent=above, usWinDescent=below,
                  sxHeight=heights[0] * DOT, sCapHeight=heights[1] * DOT, xAvgCharWidth=width * DOT, fsType=0)
    font.setupPost(isFixedPitch=1, underlinePosition=0, underlineThickness=DOT // 2)
    font.setupNameTable({'copyright': copyright, 'familyName': family, 'styleName': 'Regular',
                         'uniqueFontIdentifier': family + ' ASCII', 'fullName': family, 'psName': name + '-Regular',
                         'version': 'Version 1.0', 'licenseDescription': licence, 'licenseInfoURL': url}, mac=False)
    font.font['head'].created = font.font['head'].modified = CREATED
    font.font.recalcTimestamp = False
    font.font.flavor = 'woff2'
    font.save(os.path.join(os.path.dirname(os.path.abspath(__file__)), name + '.woff2'))


def main():
    source, licence = sys.argv[1:]
    licence = open(licence, encoding='utf-8').read()
    if source.endswith('.bdf'):
        name = 'Atarist'
        make(name, 'Atarist', read_bdf(source), (8, 16, 2), (9, 12), licence.splitlines()[0], licence,
             'https://github.com/ntwk/atarist-font')
    else:
        name = 'Atari6x6'
        make(name, 'Atari 6x6', read_emutos(source), (6, 6, 1), (4, 5), NOTICE.splitlines()[2],
             'GNU General Public License, version 3 or later. Source: ' + SOURCE, 'https://www.gnu.org/licenses/gpl-3.0.html')
        licence = NOTICE + licence
    with open(os.path.join(os.path.dirname(os.path.abspath(__file__)), name + '-LICENSE.txt'), 'w', encoding='utf-8') as f:
        f.write(licence)


if __name__ == '__main__':
    main()
