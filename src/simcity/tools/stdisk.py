# Copyright (C) 2026 Neil Rackett

"""Read files from an Atari ST .ST floppy image (raw sector dump, FAT12)."""
import struct


class STDisk:
    def __init__(self, path):
        self.d = open(path, 'rb').read()
        b = self.d[:512]
        (self.bps, self.spc, self.res, self.nfats, self.ndirs, self.nsects,
         self.media, self.spf) = struct.unpack('<HBHBHHBH', b[11:24])
        assert self.bps == 512 and self.spc >= 1 and self.nfats >= 1, "not a FAT floppy image"
        assert self.nsects * self.bps <= len(self.d), "image shorter than its BPB says"
        self.fat_off = self.res * self.bps
        self.root_off = (self.res + self.nfats * self.spf) * self.bps
        self.data_off = self.root_off + self.ndirs * 32
        self.clus_size = self.spc * self.bps

    def _fat(self, n):
        o = self.fat_off + n * 3 // 2
        v = struct.unpack('<H', self.d[o:o + 2])[0]
        return (v >> 4) if n & 1 else (v & 0xfff)

    def _chain(self, start):
        c, seen = start, set()
        while 2 <= c < 0xff0:
            assert c not in seen, "FAT loop"
            seen.add(c)
            yield c
            c = self._fat(c)

    def files(self):
        """-> {name: contents} of the files in the root directory"""
        out = {}
        for i in range(self.root_off, self.data_off, 32):
            e = self.d[i:i + 32]
            if e[0] == 0:
                break
            if e[0] == 0xe5 or e[11] & 0x18:       # deleted, a folder or the volume label
                continue
            name, ext = e[:8].decode('latin-1').rstrip(), e[8:11].decode('latin-1').rstrip()
            start, size = struct.unpack('<HI', e[26:32])
            at = [self.data_off + (c - 2) * self.clus_size for c in self._chain(start)]
            out[name + ('.' + ext if ext else '')] = b''.join(self.d[o:o + self.clus_size] for o in at)[:size]
        return out
