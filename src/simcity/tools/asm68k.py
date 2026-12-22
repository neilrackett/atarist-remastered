# Copyright (C) 2026 Neil Rackett

"""Tiny 68000 encoder (subset) with labels, branch fixups and relocation tracking.

Operands are given as small tuples:
  D(n)           data register
  A(n)           address register
  IND(n)         (An)
  POSTINC(n)     (An)+
  PREDEC(n)      -(An)
  DISP(d, n)     d16(An)
  IDX(d, n, D(m))  d8(An,Dm.w)
  ABS(addr)      absolute long (relocated!)  addr may be int or label name
  IMM(v)         #immediate (int, or label name -> relocated long)
Every absolute long that refers into the program must be relocated; ABS/IMM with
a label or with reloc=True records a relocation offset.
"""
import struct

SZ = {'b': 0, 'w': 1, 'l': 2}
MOVE_SZ = {'b': 1, 'w': 3, 'l': 2}
CC = {'ra': 0, 'sr': 1, 'hi': 2, 'ls': 3, 'cc': 4, 'hs': 4, 'cs': 5, 'lo': 5, 'ne': 6, 'eq': 7,
      'vc': 8, 'vs': 9, 'pl': 10, 'mi': 11, 'ge': 12, 'lt': 13, 'gt': 14, 'le': 15}


def D(n): return ('D', n)
def A(n): return ('A', n)
def IND(n): return ('IND', n)
def POSTINC(n): return ('POSTINC', n)
def PREDEC(n): return ('PREDEC', n)
def DISP(d, n): return ('DISP', d, n)
def IDX(d, an, dn): return ('IDX', d, an, dn)   # d8(An,Dn.w)
def ABS(a): return ('ABS', a)
def IMM(v, reloc=None): return ('IMM', v, reloc)
SP = A(7)


class Asm:
    def __init__(self, base, symbols):
        self.base = base            # image offset where this code will live
        self.buf = bytearray()
        self.labels = {}
        self.symbols = dict(symbols)
        self.fixups = []            # (pos, kind, label, extra)
        self.relocs = []            # offsets relative to self.base

    # ---- helpers --------------------------------------------------------
    @property
    def pc(self):
        return self.base + len(self.buf)

    def label(self, name):
        assert name not in self.labels, name
        self.labels[name] = self.pc

    def _w(self, v):
        self.buf += struct.pack('>H', v & 0xffff)

    def _l(self, v):
        self.buf += struct.pack('>I', v & 0xffffffff)

    def _resolve(self, v):
        if isinstance(v, str):
            if v in self.labels:
                return self.labels[v]
            if v in self.symbols:
                return self.symbols[v]
            return None
        return v

    def dc_w(self, *vals):
        for v in vals:
            self._w(v)

    def dc_l(self, *vals):
        for v in vals:
            self._l(v)

    def ds(self, n):
        self.buf += bytes(n)

    def asciz(self, s):
        """zero-terminated string, padded to an even length"""
        self.buf += s.encode('latin-1') + b'\0'
        self.align(2)

    def align(self, n=2):
        while len(self.buf) % n:
            self.buf.append(0)

    # ---- effective address encoding ------------------------------------
    def _ea(self, op, size='w'):
        """returns (mode, reg, emit_fn) where emit_fn writes extension words."""
        k = op[0]
        if k == 'D': return 0, op[1], lambda: None
        if k == 'A': return 1, op[1], lambda: None
        if k == 'IND': return 2, op[1], lambda: None
        if k == 'POSTINC': return 3, op[1], lambda: None
        if k == 'PREDEC': return 4, op[1], lambda: None
        if k == 'DISP':
            d = op[1]
            assert -32768 <= d <= 32767
            return 5, op[2], lambda: self._w(d)
        if k == 'IDX':
            d, an, dn = op[1:]
            assert -128 <= d <= 127 and dn[0] == 'D'
            return 6, an, lambda: self._w((dn[1] << 12) | (d & 0xff))
        if k == 'ABS':
            def emit():
                v = self._resolve(op[1])
                if v is None:
                    self.fixups.append((len(self.buf), 'abs', op[1], None)); v = 0
                self.relocs.append(len(self.buf))
                self._l(v)
            return 7, 1, emit
        if k == 'IMM':
            def emit():
                v = op[1]
                reloc = op[2]
                if isinstance(v, str):
                    rv = self._resolve(v)
                    if reloc is None: reloc = True
                    if rv is None:
                        assert size == 'l'
                        self.fixups.append((len(self.buf), 'abs', v, None)); rv = 0
                    v = rv
                if size == 'l':
                    if reloc: self.relocs.append(len(self.buf))
                    self._l(v)
                else:
                    assert not reloc
                    self._w(v & (0xff if size == 'b' else 0xffff))
            return 7, 4, emit
        raise ValueError(op)

    # ---- instructions -----------------------------------------------------
    def move(self, sz, src, dst):
        sm, sr, se = self._ea(src, sz)
        dm, dr, de = self._ea(dst, sz)
        self._w((MOVE_SZ[sz] << 12) | (dr << 9) | (dm << 6) | (sm << 3) | sr)
        se(); de()

    def movea(self, sz, src, an):
        assert an[0] == 'A' and sz in 'wl'
        self.move(sz, src, an)

    def moveq(self, v, dn):
        assert -128 <= v <= 127 and dn[0] == 'D'
        self._w(0x7000 | (dn[1] << 9) | (v & 0xff))

    def _imm_op(self, base, sz, imm, dst):
        dm, dr, de = self._ea(dst, sz)
        self._w(base | (SZ[sz] << 6) | (dm << 3) | dr)
        self._ea(IMM(imm), sz)[2]()
        de()

    def cmpi(self, sz, imm, dst): self._imm_op(0x0c00, sz, imm, dst)
    def subi(self, sz, imm, dst): self._imm_op(0x0400, sz, imm, dst)
    def addi(self, sz, imm, dst): self._imm_op(0x0600, sz, imm, dst)
    def andi(self, sz, imm, dst): self._imm_op(0x0200, sz, imm, dst)

    def _q(self, base, v, sz, dst):
        assert 1 <= v <= 8
        dm, dr, de = self._ea(dst, sz)
        self._w(base | ((v & 7) << 9) | (SZ[sz] << 6) | (dm << 3) | dr)
        de()

    def addq(self, sz, v, dst): self._q(0x5000, v, sz, dst)
    def subq(self, sz, v, dst): self._q(0x5100, v, sz, dst)

    def _single(self, base, sz, dst):
        dm, dr, de = self._ea(dst, sz)
        self._w(base | (SZ[sz] << 6) | (dm << 3) | dr)
        de()

    def tst(self, sz, dst): self._single(0x4a00, sz, dst)
    def not_(self, sz, dst): self._single(0x4600, sz, dst)

    def eor(self, sz, dn, dst):
        """eor Dn,<ea>"""
        dm, dr, de = self._ea(dst, sz)
        self._w(0xb100 | (dn[1] << 9) | (SZ[sz] << 6) | (dm << 3) | dr)
        de()

    def movep_load(self, d, an, dn):
        """movep.l d16(An),Dn"""
        self._w(0x0148 | (dn[1] << 9) | an); self._w(d & 0xffff)

    def movep_store(self, dn, d, an):
        """movep.l Dn,d16(An)"""
        self._w(0x01c8 | (dn[1] << 9) | an); self._w(d & 0xffff)

    def btst_imm(self, bit, dn):
        assert dn[0] == 'D'
        self._w(0x0800 | dn[1]); self._w(bit)

    def movem_w_load(self, an, dregs):
        """movem.w (An),dregs (sign-extends, An unchanged)"""
        mask = 0
        for r in dregs: mask |= 1 << r
        self._w(0x4c90 | an[1]); self._w(mask)
    def clr(self, sz, dst): self._single(0x4200, sz, dst)

    def _arith(self, base, sz, src, dn):
        """add/sub/cmp/and/or <ea>,Dn"""
        assert dn[0] == 'D'
        sm, sr, se = self._ea(src, sz)
        self._w(base | (dn[1] << 9) | (SZ[sz] << 6) | (sm << 3) | sr)
        se()

    def add(self, sz, src, dn): self._arith(0xd000, sz, src, dn)
    def sub(self, sz, src, dn): self._arith(0x9000, sz, src, dn)
    def cmp(self, sz, src, dn): self._arith(0xb000, sz, src, dn)
    def and_(self, sz, src, dn): self._arith(0xc000, sz, src, dn)
    def or_(self, sz, src, dn): self._arith(0x8000, sz, src, dn)

    def _arith_to_ea(self, base, sz, dn, dst):
        """add Dn,<ea>"""
        dm, dr, de = self._ea(dst, sz)
        self._w(base | (dn[1] << 9) | ((4 + SZ[sz]) << 6) | (dm << 3) | dr)
        de()

    def add_to(self, sz, dn, dst): self._arith_to_ea(0xd000, sz, dn, dst)

    def adda(self, sz, src, an):
        sm, sr, se = self._ea(src, sz)
        self._w(0xd000 | (an[1] << 9) | ((3 if sz == 'w' else 7) << 6) | (sm << 3) | sr)
        se()

    def cmpa(self, sz, src, an):
        sm, sr, se = self._ea(src, sz)
        self._w(0xb000 | (an[1] << 9) | ((3 if sz == 'w' else 7) << 6) | (sm << 3) | sr)
        se()

    def mulu(self, src, dn):
        sm, sr, se = self._ea(src, 'w')
        self._w(0xc0c0 | (dn[1] << 9) | (sm << 3) | sr); se()

    def divu(self, src, dn):
        sm, sr, se = self._ea(src, 'w')
        self._w(0x80c0 | (dn[1] << 9) | (sm << 3) | sr); se()

    def _shift(self, typ, left, sz, cnt, dn):
        # immediate count 1..8 or register count
        if isinstance(cnt, tuple):
            ir, c = 1, cnt[1]
        else:
            assert 1 <= cnt <= 8
            ir, c = 0, cnt & 7
        self._w(0xe000 | (c << 9) | ((1 if left else 0) << 8) | (SZ[sz] << 6) | (ir << 5) | (typ << 3) | dn[1])

    def lsl(self, sz, cnt, dn): self._shift(1, True, sz, cnt, dn)
    def lsr(self, sz, cnt, dn): self._shift(1, False, sz, cnt, dn)
    def rol(self, sz, cnt, dn): self._shift(3, True, sz, cnt, dn)

    def swap(self, dn): self._w(0x4840 | dn[1])

    def lea(self, src, an):
        sm, sr, se = self._ea(src, 'l')
        self._w(0x41c0 | (an[1] << 9) | (sm << 3) | sr); se()

    def pea(self, src):
        sm, sr, se = self._ea(src, 'l')
        self._w(0x4840 | (sm << 3) | sr); se()

    def jsr(self, dst):
        sm, sr, se = self._ea(dst, 'l')
        self._w(0x4e80 | (sm << 3) | sr); se()

    def jmp(self, dst):
        sm, sr, se = self._ea(dst, 'l')
        self._w(0x4ec0 | (sm << 3) | sr); se()

    def movem_push(self, dregs=(), aregs=()):
        """movem.l regs,-(sp)"""
        mask = 0
        for r in dregs: mask |= 1 << (15 - r)
        for r in aregs: mask |= 1 << (7 - r)
        self._w(0x48e7); self._w(mask)

    def movem_pop(self, dregs=(), aregs=()):
        """movem.l (sp)+,regs"""
        mask = 0
        for r in dregs: mask |= 1 << r
        for r in aregs: mask |= 1 << (8 + r)
        self._w(0x4cdf); self._w(mask)

    def rts(self): self._w(0x4e75)

    def bcc(self, cc, lbl, short=False):
        """branch (word displacement unless short=True)"""
        op = 0x6000 | (CC[cc] << 8)
        pos = len(self.buf)
        if short:
            self._w(op)
            self.fixups.append((pos, 'b8', lbl, pos + 2))
        else:
            self._w(op); self._w(0)
            self.fixups.append((pos + 2, 'b16', lbl, pos + 2))

    def bra(self, lbl, short=False): self.bcc('ra', lbl, short)
    def bsr(self, lbl): self.bcc('sr', lbl)

    def dbra(self, dn, lbl):
        pos = len(self.buf)
        self._w(0x51c8 | dn[1]); self._w(0)
        self.fixups.append((pos + 2, 'b16', lbl, pos + 2))

    # ---- finish --------------------------------------------------------------
    def finish(self):
        for pos, kind, lbl, ref in self.fixups:
            tgt = self._resolve(lbl)
            assert tgt is not None, f"undefined label {lbl}"
            if kind == 'abs':
                self.buf[pos:pos + 4] = struct.pack('>I', tgt)
            elif kind == 'b16':
                disp = tgt - (self.base + ref)
                assert -32768 <= disp <= 32767, (lbl, disp)
                self.buf[pos:pos + 2] = struct.pack('>h', disp)
            elif kind == 'b8':
                disp = tgt - (self.base + ref)
                assert -128 <= disp <= 127 and disp != 0, (lbl, disp)
                self.buf[pos + 1] = disp & 0xff
        return bytes(self.buf)
