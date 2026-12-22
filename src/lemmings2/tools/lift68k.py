# Copyright (C) 2026 Neil Rackett

"""Lifts 68000 machine code back into vasm source that can be changed and
assembled somewhere else.

lift() disassembles a range of an image with capstone and gives every
instruction a label (L + its address). Branches and pc-relative operands
that stay inside the range use those labels; anything that leaves it is
made absolute, through a thunk at the end where a short branch can't reach.
Assembled unchanged at its own address the result is byte for byte the
code it came from: original() gives the source to prove that for a range.

Changes are made by address: `edits` maps the address of an instruction
to the lines that replace it and the text it is expected to be now, so a
change can never land on the wrong instruction.
"""
import re
import capstone

_CC = ('ra', 'sr', 'hi', 'ls', 'cc', 'cs', 'ne', 'eq', 'vc', 'vs', 'pl', 'mi',
       'ge', 'lt', 'gt', 'le')
_UNSIZED = ('lea', 'pea', 'exg', 'btst', 'bset', 'bclr', 'bchg', 'tas',
            'nbcd', 'abcd', 'sbcd', 'st', 'sf', *('s' + cc for cc in _CC[2:]))


def _is_branch(base):
    return base[0] == 'b' and base[1:] in _CC


def _convert(mn, ops, inside, relocate, thunks, tag):
    """One capstone instruction -> vasm text, or None if it isn't 68000 code."""
    if '*' in ops or '[' in ops or 'invalid' in ops:
        return None
    base, _, size = mn.partition('.')
    label = lambda t: f'L{t:06x}'

    if _is_branch(base) or base.startswith('db'):
        parts = [p.strip() for p in ops.split(',')]
        target = int(parts[-1].lstrip('$'), 16)
        if target & 1:
            return None
        op = 'dbf' if base == 'dbra' else base
        if _is_branch(base):
            op += '.s' if size == 'b' else '.w'
        if inside(target):
            parts[-1] = label(target)
        elif not relocate:
            parts[-1] = f'${target:x}'
        elif base == 'bra':
            return f'jmp\t(${target:x}).l'
        elif base == 'bsr':
            return f'jsr\t(${target:x}).l'
        else:
            thunks.add(target)
            parts[-1] = f'{tag}_{target:06x}'
            op = op.replace('.s', '.w')
        return f'{op}\t' + ','.join(parts)

    op = base if base in _UNSIZED else mn
    o = re.sub(r',\s+', ',', ops)

    def pcrel(m):
        target = int(m.group(1), 16)
        index = m.group(2) or ''
        if inside(target):
            return f'{label(target)}(pc{index})'
        if not relocate:
            return f'${target:x}(pc{index})'
        if index:
            raise ValueError(f'pc-relative table outside the range: {mn} {ops}')
        return f'(${target:x}).l'
    o = re.sub(r'\$([0-9a-f]+)\(pc((?:,[da]\d\.[wl])?)\)', pcrel, o)

    def absolute(m):
        value, width = int(m.group(1), 16), m.group(2)
        if relocate and inside(value) and base in ('lea', 'pea', 'jmp', 'jsr'):
            return label(value)
        if width == 'w' and value >= 0x8000:
            value |= 0xffff0000
        return f'(${value:x}).{width}'
    o = re.sub(r'\$([0-9a-f]+)\.(w|l)', absolute, o)

    if base in ('btst', 'bset', 'bclr', 'bchg') and ',#' in o:
        return None
    m = re.search(r'\$([0-9a-f]+)\(a\d,[da]\d\.', o)
    if m and int(m.group(1), 16) > 0x80:
        return None                      # 68020 full extension word: data
    if base == 'moveq':
        m = re.match(r'#\$([0-9a-f]+),(d\d)', o)
        value = int(m.group(1), 16)
        o = f'#{value - 256 if value > 127 else value},{m.group(2)}'
    return f'{op}\t{o}'


def lift(image, base, start, end, edits=None, relocate=True):
    """-> list of source lines for image[start:end] (addresses, not offsets).

    edits: {address: (expected text, [replacement lines])}
    """
    tag = f'T{start:06x}'               # names this range's thunks
    md = capstone.Cs(capstone.CS_ARCH_M68K,
                     capstone.CS_MODE_BIG_ENDIAN | capstone.CS_MODE_M68K_000)
    md.skipdata = True
    instructions = list(md.disasm(image[start - base:end - base], start))
    addresses = {i.address for i in instructions}
    inside = lambda t: t in addresses
    edits = dict(edits or {})
    thunks = set()
    out = []
    for i in instructions:
        text = None
        if not i.mnemonic.startswith('.'):
            text = _convert(i.mnemonic, i.op_str, inside, relocate, thunks, tag)
        if text is None:
            raise ValueError(f'not code at ${i.address:x}: {i.bytes.hex()}')
        lines = [text]
        if i.address in edits:
            expected, lines = edits.pop(i.address)
            if text.replace('\t', ' ') != expected:
                raise ValueError(f'${i.address:x} is "{text}", expected "{expected}"')
        out.append(f'L{i.address:06x}:')
        out += [f'\t{line}' for line in lines]
    if edits:
        raise ValueError('no instruction at ' + ', '.join(f'${a:x}' for a in edits))
    for target in sorted(thunks):
        out.append(f'{tag}_{target:06x}:\tjmp\t(${target:x}).l')
    return out


def original(image, base, start, end):
    """-> source for the range unchanged, to assemble at its own address"""
    return [f'\torg\t${start:x}'] + lift(image, base, start, end, relocate=False)
