# Copyright (C) 2026 Neil Rackett

"""Atari TOS PRG loader/editor with relocation-table support."""
import struct


class PRG:
    def __init__(self, d):
        """d: the PRG file's contents"""
        assert d[:2] == b'\x60\x1a'
        self.tlen, self.dlen, self.blen, slen = struct.unpack('>IIII', d[2:18])
        assert d[26:28] == b'\0\0'      # absflag: it has a relocation table
        T = 28
        self.img = bytearray(d[T:T + self.tlen + self.dlen])   # text+data image, offset 0 = text start
        ro = T + self.tlen + self.dlen + slen
        first = struct.unpack('>I', d[ro:ro + 4])[0]
        self.edits = []                # every patch(): (offset, bytes, relocs)
        self.relocs = set()
        if first:
            off = first
            self.relocs.add(off)
            p = ro + 4
            while p < len(d) and d[p] != 0:
                b = d[p]; p += 1
                if b == 1:
                    off += 254
                else:
                    off += b
                    self.relocs.add(off)

    # --- accessors -------------------------------------------------------
    def l(self, off):
        return struct.unpack('>I', self.img[off:off + 4])[0]

    @property
    def data_end(self):
        return self.tlen + self.dlen

    # --- editing -----------------------------------------------------------
    def patch(self, off, data, relocs=(), expect=None, allow_drop=()):
        """Overwrite bytes at image offset `off`.  `relocs` are offsets (relative to
        `off`) of longs inside `data` that need relocation.  Existing relocs inside
        the patched range must be listed in allow_drop (relative offsets) or it fails."""
        data = bytes(data)
        if expect is not None:
            cur = bytes(self.img[off:off + len(expect)])
            assert cur == bytes(expect), f"patch @{off:#x}: found {cur.hex()} expected {bytes(expect).hex()}"
        inside = sorted(r for r in self.relocs if off - 3 <= r < off + len(data))
        for r in inside:
            assert r >= off and r + 4 <= off + len(data), f"reloc {r:#x} straddles patch @{off:#x}"
            assert (r - off) in allow_drop or (r - off) in relocs, f"patch @{off:#x} would drop reloc at +{r - off:#x}"
            self.relocs.discard(r)
        self.img[off:off + len(data)] = data
        self.edits.append((off, data, sorted(relocs)))
        for r in relocs:
            assert (off + r) % 2 == 0
            self.relocs.add(off + r)

    def append_data(self, size):
        """Grow the data segment by `size` zero bytes at its end; shift every
        relocated reference into BSS.  Returns the offset of the new area."""
        assert size % 4 == 0
        old_end = self.data_end
        for r in self.relocs:
            v = self.l(r)
            if v >= old_end:
                self.img[r:r + 4] = struct.pack('>I', v + size)
        self.img[old_end:old_end] = bytes(size)
        self.dlen += size
        return old_end
