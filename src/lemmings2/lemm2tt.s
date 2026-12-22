; Copyright (C) 2026 Neil Rackett

; LEMMING2.PRG - starts Lemmings 2, and on a TT plays it in TT medium
;
; The game here is PP's hard disk version: START.TOS, which unpacks a
; loader that reads the whole disk (L2RD) into RAM at 1MB, takes over the
; machine, and runs the game's own boot code with its disk reads pointed
; at that copy.
;
; This loads START.TOS without starting it, and changes the end of its
; unpacker to come back here (hook) once the loader is unpacked. There
; the loader is changed before it runs. On every machine, it no longer
; shows its screen of text about the machine and waits for a key: it
; goes straight on to the game. That screen was also the way to its
; settings for a Mega STE's, Falcon's or TT's speed and caches (M), which
; stay as it finds them.
;
; On a TT, for TT medium, it is changed in four more ways:
;
;   - It reads the disk into TT RAM, not to 1MB, and looks for it there:
;     the game's two 640x480 screens need the room in ST RAM.
;   - Before it jumps to the game's boot code it comes back here once
;     more (resident), to copy the TT code (tt.s) to where it runs. By
;     then the loader owns the machine, so nothing else is using that
;     memory.
;   - When the game is unpacked, it calls that code to patch the game.
;   - It no longer hooks F9, GameX's save and quit. That copies the bottom
;     megabyte over 1MB, where the screens now are, and a state saved
;     like that could not be loaded again.
;
; Both programs are checked first: if START.TOS or its loader isn't the
; one this was written for, it is run as it is.
;
; A TT without TT RAM but with 4MB of ST RAM keeps the disk at 2MB. A TT
; with less, or with a Shift key held down as this starts, plays in ST
; low like any other machine.

BLOB		equ	$150000		; as in tt.s
BOOT		equ	$e0000		; the game's boot code, when loaded
DISK_SIZE	equ	819200		; L2RD
DISK_AT		equ	$100400		; where the loader reads it to
DISK_HIGH	equ	$200400		;   and where it goes without TT RAM
UNPACKER_END	equ	$d8		; in START.TOS: the unpacker's last
					;   14 bytes, and where it runs them
UNPACKER_RUNS	equ	$100+$ac4c+UNPACKER_END-$32	; from the basepage

; The loader, from its first instruction
L_PALETTE	equ	$13a		; pea grey(pc): the text's colours
L_TEXT		equ	$14e		; bsr text, then wait for a key
L_AFTER_TEXT	equ	$182
L_BLACK		equ	$b0c		; 16 colours, all black
L_READ		equ	$268		; pea DISK_AT: Fread's buffer
L_DIR1		equ	$2cc		; lea DISK_AT+$1400,a0: directory
L_BOOT		equ	$300		; jmp BOOT
L_SECTORS1	equ	$306		; lea DISK_AT+$2800,a0: sector 0
L_SECTORS2	equ	$330
L_DIR2		equ	$37e
L_GAMEX		equ	$38e		; the F9 hook, then jmp $1000.w
L_DIR3		equ	$3da

	section	text

start:
	movea.l	4(sp),a5		; basepage
	lea	stack,sp
	move.l	$c(a5),d0		; keep only what we use
	add.l	$14(a5),d0
	add.l	$1c(a5),d0
	addi.l	#$100,d0
	move.l	d0,-(sp)
	move.l	a5,-(sp)
	clr.w	-(sp)
	move.w	#$4a,-(sp)		; Mshrink
	trap	#1
	lea	12(sp),sp

	pea	machine(pc)
	move.w	#38,-(sp)		; Supexec
	trap	#14
	addq.l	#6,sp

	; TT medium: on a TT, with no Shift key down, and with somewhere
	; other than 1MB to keep the disk
	tst.b	is_tt
	beq.s	.load
	move.w	#-1,-(sp)
	move.w	#11,-(sp)		; Kbshift
	trap	#13
	addq.l	#4,sp
	andi.w	#3,d0
	bne.s	.load
	move.w	#1,-(sp)		; TT RAM only
	move.l	#DISK_SIZE,-(sp)
	move.w	#$44,-(sp)		; Mxalloc
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bgt.s	.room
	cmpi.l	#DISK_HIGH+DISK_SIZE+$38000,phystop
	blt.s	.load
	move.l	#DISK_HIGH,d0
.room:	move.l	d0,disk
	st	tt_medium

.load:	clr.l	-(sp)
	pea	tail(pc)
	pea	name(pc)
	move.w	#3,-(sp)		; load, don't go
	move.w	#$4b,-(sp)		; Pexec
	trap	#1
	lea	16(sp),sp
	tst.l	d0
	ble.s	missing
	move.l	d0,child

	movea.l	d0,a0			; is it the START.TOS we know?
	lea	$100+UNPACKER_END(a0),a0
	lea	unpacker(pc),a1
	moveq	#14-1,d0
.same:	cmpm.b	(a0)+,(a1)+
	bne.s	run
	dbf	d0,.same
	lea	hook(pc),a1		; its unpacker ends here instead
	move.w	#$4ef9,-14(a0)
	move.l	a1,-12(a0)
	pea	flush(pc)
	move.w	#38,-(sp)
	trap	#14
	addq.l	#6,sp

run:	clr.l	-(sp)
	move.l	child,-(sp)
	clr.l	-(sp)
	move.w	#4,-(sp)		; go
	move.w	#$4b,-(sp)
	trap	#1
	lea	16(sp),sp
	bra.s	exit

missing:
	pea	nofile(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	move.w	#7,-(sp)		; Crawcin
	trap	#1
	addq.l	#2,sp
exit:	clr.w	-(sp)
	trap	#1

; Supervisor: is this a TT, which processor, and where does ST RAM end?
machine:
	move.l	$42e.w,phystop
	move.l	$5a0.w,d0		; cookie jar: none before TOS 1.06
	beq.s	.done
	movea.l	d0,a0
.next:	move.l	(a0)+,d0
	beq.s	.done
	move.l	(a0)+,d1
	cmpi.l	#'_CPU',d0
	bne.s	.mch
	move.w	d1,cpu			; 0, 10, 20, 30, 40 or 60
.mch:	cmpi.l	#'_MCH',d0
	bne.s	.next
	cmpi.l	#$00020000,d1
	seq	is_tt
	bra.s	.next
.done:	rts

; Supervisor: the code we changed may be in the processor's caches, if it
; has them.
flush:
	move.w	cpu(pc),d0
	cmpi.w	#20,d0
	blt.s	.done
	cmpi.w	#40,d0
	bge.s	.c040
	dc.l	$4e7a0002		; movec cacr,d0
	ori.w	#$0808,d0		; clear both
	dc.l	$4e7b0002		; movec d0,cacr
	rts
.c040:	dc.w	$f4f8			; cpusha bc
.done:	rts

; The end of START.TOS's unpacker, as it must be...
unpacker:
	dc.w	$47fa,$fffe		; lea *(pc),a3: where it runs, the
	dc.w	$429a			; .clear: clr.l (a2)+    end of what
	dc.w	$b7ca			; cmpa.l a2,a3           it clears
	dc.w	$6efa			; bgt.s .clear
	dc.w	$2040			; movea.l d0,a0: the loader
	dc.w	$4ed0			; jmp (a0)

; ...and what runs in its place. a5: START.TOS's basepage, a2: where to
; clear from, d0: the loader. User mode, on START.TOS's stack.
hook:
	movea.l	a5,a3
	adda.l	#UNPACKER_RUNS,a3
.clear:	clr.l	(a2)+
	cmpa.l	a2,a3
	bgt.s	.clear
	movea.l	d0,a4

	; No screen of text: black, and on past the text and the wait.
	lea	textscreen(pc),a0
	bsr	known
	bne.s	.go
	move.w	#L_BLACK-L_PALETTE-2,L_PALETTE+2(a4)
	move.l	#$60000000+L_AFTER_TEXT-L_TEXT-2,L_TEXT(a4)	; bra.w

	tst.b	tt_medium
	beq.s	.flush
	lea	loader(pc),a0
	bsr	known
	bne.s	.flush
	move.l	disk(pc),d1
	move.l	d1,L_READ+2(a4)
	addi.l	#$1400,d1
	move.l	d1,L_DIR1+2(a4)
	move.l	d1,L_DIR2+2(a4)
	move.l	d1,L_DIR3+2(a4)
	addi.l	#$1400,d1
	move.l	d1,L_SECTORS1+2(a4)
	move.l	d1,L_SECTORS2+2(a4)
	lea	resident(pc),a0
	move.l	a0,L_BOOT+2(a4)
	lea	L_GAMEX(a4),a0
	move.w	#$4eb9,(a0)+		; jsr BLOB
	move.l	#BLOB,(a0)+
	move.l	#$4ef81000,(a0)+	; jmp $1000.w
.flush:	pea	flush(pc)
	move.w	#38,-(sp)
	trap	#14
	addq.l	#6,sp
.go:	movea.l	a4,a0
	jmp	(a0)

; Is the loader at a4 what the list at a0 says, everywhere on it?
; -> Z set if so. A list is offset, bytes less one, the bytes; -1 ends it.
known:
	move.w	(a0)+,d1
	bmi.s	.yes
	lea	(a4,d1.w),a1
	move.w	(a0)+,d1
.same:	cmpm.b	(a0)+,(a1)+
	bne.s	.no
	dbf	d1,.same
	bra.s	known
.yes:	moveq	#0,d1
.no:	rts

; Called by the loader in place of its jump to the game's boot code.
; Supervisor mode, TOS gone, and this program about to be loaded over.
resident:
	lea	blob(pc),a0
	lea	BLOB,a1
	move.w	#(blob_end-blob+3)/4-1,d0
.copy:	move.l	(a0)+,(a1)+
	dbf	d0,.copy
	bsr	flush
	jmp	BOOT

; What the loader must have where it is changed, for known: the screen
; of text, then what TT medium changes.
textscreen:
	dc.w	L_PALETTE,4-1
	dc.w	$487a,$aec-L_PALETTE-2		; pea grey(pc)
	dc.w	L_TEXT,4-1
	dc.w	$6100,$880-L_TEXT-2		; bsr text
	dc.w	-1
loader:
	dc.w	L_READ,6-1
	dc.w	$4879,DISK_AT>>16,DISK_AT&$ffff
	dc.w	L_DIR1,6-1
	dc.w	$41f9,(DISK_AT+$1400)>>16,(DISK_AT+$1400)&$ffff
	dc.w	L_BOOT,6-1
	dc.w	$4ef9,BOOT>>16,BOOT&$ffff
	dc.w	L_SECTORS1,6-1
	dc.w	$41f9,(DISK_AT+$2800)>>16,(DISK_AT+$2800)&$ffff
	dc.w	L_SECTORS2,6-1
	dc.w	$41f9,(DISK_AT+$2800)>>16,(DISK_AT+$2800)&$ffff
	dc.w	L_DIR2,6-1
	dc.w	$41f9,(DISK_AT+$1400)>>16,(DISK_AT+$1400)&$ffff
	dc.w	L_GAMEX,18-1
	dc.w	$43f8,$1220,$32fc,$4ef9,$22bc,$0000,$08ea,$4ef8,$1000
	dc.w	L_DIR3,6-1
	dc.w	$41f9,(DISK_AT+$1400)>>16,(DISK_AT+$1400)&$ffff
	dc.w	-1

name:	dc.b	"START.TOS",0
tail:	dc.b	0,0
nofile:	dc.b	"LEMMING2.PRG needs START.TOS and the",13,10
	dc.b	"rest of Lemmings 2 in its folder.",13,10,0
	even

disk:		dc.l	0		; where the disk is read to
child:		dc.l	0		; START.TOS's basepage
phystop:	dc.l	0
cpu:		dc.w	0		; the _CPU cookie: 0 for a 68000
is_tt:		dc.b	0
tt_medium:	dc.b	0		; play the levels in TT medium
	even

blob:	incbin	"tt.bin"
	even
blob_end:

	section	bss
	ds.b	1024
stack:
