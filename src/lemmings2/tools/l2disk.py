# Copyright (C) 2026 Neil Rackett

"""Reads files out of L2RD, the Lemmings 2 disk as the hard disk version
keeps it, and unpacks Rob Northen (RNC method 1) compression.

L2RD is the game's own disk format: 512-byte sectors, of which a file uses
the first 510, counted from $2800 into the image, and a directory of
20-byte entries at $14D6:

    type.b  name[8]  ext[3]  next.w  first.w  size.l

Type 1 is a file and `first` its first sector; type 3 is a folder and
`first` the offset of its first entry. `next` is the offset of the next
entry in the same folder, $FFFF at the end. Offsets count from $14D6.
"""
import struct

DIR_OFFSET = 0x14d6
DATA_OFFSET = 0x2800
SECTOR = 512
PAYLOAD = 510


def directory(image):
    """-> {name: (first sector, size)} for the files in the root folder"""
    files = {}
    offset = 0
    while offset != 0xffff:
        pos = DIR_OFFSET + offset
        kind = image[pos]
        name = image[pos + 1:pos + 9].rstrip(b'\0').decode('ascii')
        ext = image[pos + 9:pos + 12].rstrip(b'\0').decode('ascii')
        offset, first, size = struct.unpack('>HHI', image[pos + 12:pos + 20])
        if kind == 1 and name:
            files[name + ('.' + ext if ext else '')] = (first, size)
    return files


def read_file(image, name):
    sector, size = directory(image)[name]
    out = bytearray()
    pos = DATA_OFFSET + sector * SECTOR
    while len(out) < size:
        out += image[pos:pos + PAYLOAD]
        pos += SECTOR
    return bytes(out[:size])


class _Bits:
    def __init__(self, data, pos):
        self.d, self.p = data, pos
        self.buf = self._word(pos)
        self.count = 16

    def _word(self, p):
        return int.from_bytes(self.d[p:p + 2], 'little')

    def advance(self, n):
        self.buf >>= n
        self.count -= n
        if self.count < 16:
            self.p += 2
            self.buf |= self._word(self.p) << self.count
            self.count += 16

    def read(self, n):
        v = self.buf & ((1 << n) - 1)
        self.advance(n)
        return v

    def fix(self):
        """after raw bytes were taken from the stream at self.p"""
        self.count -= 16
        self.buf &= (1 << self.count) - 1
        self.buf |= self._word(self.p) << self.count
        self.count += 16


def _table(bits):
    lens = [bits.read(4) for _ in range(bits.read(5))]
    table, code = [], 0
    for ln in range(1, 16):
        for value, l in enumerate(lens):
            if l == ln:
                mirrored = int(format(code, f'0{ln}b')[::-1], 2)
                table.append((mirrored, ln, value))
                code += 1
        code <<= 1
    return table


def _huff(table, bits):
    for code, ln, value in table:
        if bits.buf & ((1 << ln) - 1) == code:
            bits.advance(ln)
            if value >= 2:
                value = (1 << (value - 1)) | bits.read(value - 1)
            return value
    raise ValueError('bad RNC data')


def unrnc(data):
    """Unpacks an RNC method 1 file; returns other data unchanged."""
    if data[:4] != b'RNC\x01':
        return data
    out_len, = struct.unpack('>I', data[4:8])
    out = bytearray()
    bits = _Bits(data, 18)
    bits.advance(2)
    while len(out) < out_len:
        raw, dist, length = _table(bits), _table(bits), _table(bits)
        chunks = bits.read(16)
        while True:
            n = _huff(raw, bits)
            if n:
                out += data[bits.p:bits.p + n]
                bits.p += n
                bits.fix()
            chunks -= 1
            if chunks <= 0:
                break
            d = _huff(dist, bits) + 1
            n = _huff(length, bits) + 2
            for _ in range(n):
                out.append(out[-d])
    return bytes(out)


def game(path):
    """-> the game itself: the file L2 on the disk at path, unpacked"""
    with open(path, 'rb') as f:
        return unrnc(read_file(f.read(), 'L2'))
