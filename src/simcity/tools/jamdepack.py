# Copyright (C) 2026 Neil Rackett

"""JAM Packer 1.1 (Bytekiller-style) depacker."""
import struct


def depack(buf):
    """buf: bytes that end where the packed stream does, as it is read backwards"""
    pos = len(buf)
    def rl():
        nonlocal pos
        pos -= 4
        return struct.unpack('>I', buf[pos:pos+4])[0]
    outlen, crc, d0 = rl(), rl(), rl()
    crc ^= d0
    def getbit():
        nonlocal d0, crc
        bit, d0 = d0 & 1, d0 >> 1
        if d0 == 0:
            n = rl(); crc ^= n
            bit, d0 = n & 1, (n >> 1) | 0x80000000
        return bit
    def getbits(n):
        v = 0
        for _ in range(n):
            v = (v << 1) | getbit()
        return v
    out = bytearray(outlen)
    a2 = outlen
    while a2 > 0:
        if not getbit():
            if getbit():
                # 01 + 8 bit offset, copy 2
                off = getbits(8); cnt = 2
            else:
                n = getbits(3) + 1
                for _ in range(n):
                    a2 -= 1; out[a2] = getbits(8)
                continue
        else:
            t = getbits(2)
            if t == 3:
                n = getbits(8) + 9
                for _ in range(n):
                    a2 -= 1; out[a2] = getbits(8)
                continue
            elif t == 2:
                cnt = getbits(8) + 1
                off = getbits(12)
            else:
                cnt = t + 3
                off = getbits(9 + t)
        for _ in range(cnt):
            a2 -= 1
            out[a2] = out[a2 + off]
    assert crc == 0, "depack checksum mismatch"
    return bytes(out)
