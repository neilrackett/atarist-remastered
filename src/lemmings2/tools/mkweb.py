#!/usr/bin/env python3
# Copyright (C) 2026 Neil Rackett

"""Puts LEMMING2.PRG in a script for the web page, without the game's code.

    mkweb.py L2RD PRG OUT

LEMMING2.PRG has some of the game's routines in it, changed (see mktt.py),
and the bytes it checks for before it patches the game. Wherever four or
more bytes of it are also in the game they are left out, and listed as
where they go, where they are in the game and how many: the page copies
them from the user's own. What ships is only what isn't in the game.
"""
import base64
import json
import sys

import l2disk

SHORTEST = 4


def longest(game, wanted):
    """-> (where, length) of the longest start of `wanted` in `game`"""
    where, length = -1, 0
    n = SHORTEST
    while n <= len(wanted):
        at = game.find(wanted[:n], max(where, 0))
        if at < 0:
            break
        where, length = at, n
        n += 1
    return where, length


def main():
    disk, prg, out = sys.argv[1:]
    game = l2disk.game(disk)
    program = open(prg, 'rb').read()
    ours = bytearray(program)
    copies = []
    # most of it isn't in the game, which takes a while to search
    starts = {game[i:i + SHORTEST] for i in range(len(game) - SHORTEST + 1)}
    at = 0
    while at < len(program):
        if program[at:at + SHORTEST] not in starts:
            at += 1
            continue
        where, length = longest(game, program[at:])
        copies.append((at, where, length))
        ours[at:at + length] = bytes(length)
        at += length
    check = bytearray(ours)
    for to, where, length in copies:
        check[to:to + length] = game[where:where + length]
    assert check == program
    with open(out, 'w') as f:
        f.write("// Copyright (C) 2026 Neil Rackett\n\n")
        f.write('Remastered.data.lemmings2 = {\n')
        f.write(f'\tprogram: "{base64.b64encode(ours).decode()}",\n')
        f.write(f'\tcopies: {json.dumps(copies, separators=(",", ":"))},\n}};\n')
    kept = len(program) - sum(length for _, _, length in copies)
    print(f'{out}: {kept} bytes of our own, {len(copies)} pieces of the game to copy in')


if __name__ == '__main__':
    main()
