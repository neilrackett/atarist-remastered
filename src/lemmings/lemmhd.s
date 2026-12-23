; Copyright (C) 2026 Neil Rackett

; LEMMINGS.PRG - hard disk launcher for Lemmings
; (the Replicants / ST Amigos "filed" crack, as found on the .st images)
;
; The crack keeps the game as ordinary files, but only its first stage
; reads them through GEMDOS. Everything after that is loaded by three
; small FAT readers that drive the floppy controller directly, because
; by then the game has overwritten TOS from $200 upwards:
;
;   loader 1  in BOOT, at $70E38 after depacking   (loads "main" = AIN)
;   loader 2  in INTROPAR.T2, file offset $248     (loads "code" = CODE)
;   loader 3  resident at $7FD00, installed by the crack's launcher;
;             the intro (AIN) and the game (CODE) are patched by the crack
;             to call it for every other file
;
; This launcher reads every game file into RAM at 1MB and above while
; TOS is still alive, then runs the crack's own launcher (see blob, below)
; from just past its cracktro and level prompt, and, just before that
; hands over to BOOT, points all three loaders at a small copy routine
; that serves files from that RAM. The game itself only uses the bottom
; 512K, so it never touches the cache.
;
; On machines with DMA sound it also loads SAMPLES.DAT (the Amiga
; version's sound effects) and patches the game to play them: see
; codehook and hk_sfx in the server.
;
; On a 68030 (TT) it also moves the MMU's translation tree, which TOS
; keeps at $700 where the game loads, up to the server: see setup030.
; And on a TT it patches the game to leave the video sync alone: see
; ttpatches in the server.
;
; That needs 2MB or more, and from a floppy it would be a long wait. So
; run from a floppy, whatever the memory, the cache holds only what has
; to be in RAM (INTROPAR.T2, for its loader, and the samples), and the
; server reads every other file from the floppy when the game asks for
; it, as the crack's loaders did: see fdload in the server. Those can't
; be left to do it themselves: they count on 10 sectors to a track, and
; with the samples the files need a disk of 11. That cache fits in a 1MB
; machine, at the top of its memory.
;
; Built with HOLIDAY defined it is instead the launcher for the Amiga's
; Christmas and Holiday Lemmings, which are new levels and pictures for
; the same game: see HOLIDAY.DAT, below. That one goes straight from the
; Psygnosis and DMA logos to the game, without the intro. Its menu's Quit
; goes back to the desktop: see keep and quit.
;
; Build with make (vasm, -Ftos). The web page fills in what isn't ours.

CACHE		equ	$100000		; server code, directory, then file data
	ifd	HOLIDAY
FULLROOM	equ	$98000		; what every game file takes there
KEPTPAL		equ	$84000		; what quit puts back: 256 colours, and
KEPTMEM		equ	KEPTPAL+1024	;   low memory (from FDFLOOR up)
	else
FULLROOM	equ	$ba000		; what every game file takes there
	endc
FDROOM		equ	$38000		; the cache when the rest stays on floppy,
FDFLOOR		equ	$84000		;   and the lowest it may start: the game
					;   writes up to $81400
FATSECS		equ	6		; the most of a floppy's FAT and root
ROOTSECS	equ	14		;   directory we have room to read
STUB3		equ	$7fd00		; where the crack installs loader 3
BOOTLDR		equ	$70e38		; loader 1, inside BOOT once depacked
INTRO_LDR	equ	$248		; loader 2, offset inside INTROPAR.T2
BLOBSIZE	equ	2840		; the crack's own launcher, unpacked: see blob
BLOB_LOADS	equ	$ae		; blob code after its cracktro and prompt
BLOB_HANDOVER	equ	$10c		; "move.w #$134,$70a90.l / rts" in the blob
BLOB_TOCODE1	equ	$13e		; "move.l #$166,$2c00.w": the intro's way in
BLOB_TOCODE2	equ	$1d4		; "move.l #$166,$10244": INTROPAR.T2's way in
LOWLIMIT	equ	$5f000		; the crack loads data from $60000 up
ENTSZ		equ	20		; dir entry: name[11], pad, addr.l, size.l
BARW		equ	39		; progress bar cells: one line in low res
CHUNK		equ	$8000		; bytes read between progress bar updates
PERFILE		equ	$4000		; progress per file opened: a floppy takes
					; as long as reading about 18K to find one

; SAMPLES.DAT is the Amiga's sounds, and is made by the web page:
;
;   'LSFX', NSAMPLES.w, 1.w		1 is the STE's 12517 Hz
;   offset.l, length.l			of each, from the 'LSFX': both even,
;					and a length of 0 if there isn't one
;   the sounds, signed 8-bit
;
; They are in this order, which SAMPLES in docs/lemmings/lemmings.js must
; have too.
S_CHAIN		equ	0
S_CHANGEOP	equ	1
S_CHINK		equ	2
S_DIE		equ	3
S_DOOR		equ	4
S_ELECTRIC	equ	5
S_EXPLODE	equ	6
S_FIRE		equ	7
S_GLUG		equ	8
S_LETSGO	equ	9
S_MOUSEPRE	equ	10
S_OHNO		equ	11
S_SPLASH	equ	12
S_SPLAT		equ	13
S_TENTON	equ	14
S_THUD		equ	15
S_THUNK		equ	16
S_TING		equ	17
S_YIPPEE	equ	18
NSAMPLES	equ	19
S_TRAP		equ	-1		; chosen by trap type

	section	text

start:
	move.l	4(sp),a5		; basepage
	lea	mystack,sp

	pea	banner(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp

	; Our own image must lie below $60000, which the crack loads into.
	move.l	a5,d0
	add.l	#$100,d0
	add.l	$c(a5),d0		; p_tlen
	add.l	$14(a5),d0		; p_dlen
	add.l	$1c(a5),d0		; p_blen
	cmp.l	#LOWLIMIT,d0
	bhi	err_low

	; The cache must fit below both phystop and the top of our TPA.
	pea	getphys(pc)
	move.w	#38,-(sp)		; Supexec
	trap	#14
	addq.l	#6,sp
	move.l	phys,d0
	cmp.l	4(a5),d0		; p_hitpa
	bls.s	.lim
	move.l	4(a5),d0
.lim:	move.l	d0,limit

	; Where the cache goes, and what goes in it. From a hard disk, at
	; 1MB, and every file. From a floppy, only what has to be in RAM:
	; at 1MB too if there is memory there, or else at the top of it.
	move.w	#$19,-(sp)		; Dgetdrv
	trap	#1
	addq.l	#2,sp
	move.w	d0,drive
	lea	files(pc),a0
	move.l	#CACHE,d1
	move.l	limit,d2
	cmp.w	#2,d0
	blo.s	.fd
	cmp.l	#CACHE+FULLROOM,d2
	bhs.s	.base
	bra	err_mem
.fd:
	ifd	HOLIDAY
	pea	n_top(pc)		; Dsetpath("\"), where the files are: run
	move.w	#$3b,-(sp)		;   from the desktop we start in AUTO
	trap	#1
	addq.l	#6,sp
	move.l	limit,d2
	move.l	#CACHE,d1
	endc
	lea	fdfiles(pc),a0
	st	floppy
	cmp.l	#CACHE+FDROOM,d2
	bhs.s	.base
	move.l	d2,d1
	sub.l	#FDROOM,d1
	and.w	#$fff0,d1
	cmp.l	#FDFLOOR,d1
	blo	err_mem
.base:	move.l	d1,cache
	move.l	a0,names

	; Copy the file server up to the cache. It is position independent
	; and finds its directory immediately after itself. The addresses
	; in its patches are made for a cache at CACHE.
	lea	srv(pc),a0
	movea.l	cache,a1
	move.w	#(srv_end-srv)/2-1,d0
.cp:	move.w	(a0)+,(a1)+
	dbra	d0,.cp
	move.l	cache,d1
	movea.l	d1,a1
	sub.l	#CACHE,d1
	lea	relocs(pc),a0
.rel:	move.w	(a0)+,d0
	beq.s	.reld
	add.l	d1,(a1,d0.w)
	bra.s	.rel
.reld:
	tst.b	floppy
	beq.s	.nofd
	bsr	fdsetup
.nofd:

	; Add up the sizes of the files we are about to load, for the
	; progress bar. One pass over the directory: a search for each file
	; would cost a floppy seconds.
	move.w	#$2f,-(sp)		; Fgetdta
	trap	#1
	addq.l	#2,sp
	movea.l	d0,a3
	moveq	#0,d6			; total
	clr.w	-(sp)			; Fsfirst("*.*", normal files)
	pea	n_all(pc)
	move.w	#$4e,-(sp)
	trap	#1
	addq.l	#8,sp
.sz:	tst.l	d0
	bne.s	.szd
	lea	30(a3),a0		; DTA name: one we'll load?
	movea.l	names,a1
.szf:	bsr	streq
	beq.s	.sza
.szs:	tst.b	(a1)+
	bne.s	.szs
	tst.b	(a1)
	bne.s	.szf
	move.w	snd,d0			; SAMPLES.DAT, which loads only with
	btst	#1,d0			; DMA sound
	beq.s	.szn
	lea	n_sfx(pc),a1
	bsr	streq
	bne.s	.szn
.sza:	add.l	26(a3),d6		; DTA file length
	add.l	#PERFILE,d6
.szn:	move.w	#$4f,-(sp)		; Fsnext
	trap	#1
	addq.l	#2,sp
	bra.s	.sz
.szd:	move.l	d6,total
	clr.l	done
	clr.w	drawn
	pea	m_bar(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	tst.b	floppy			; from a floppy, in a machine that
	beq.s	.hdd			;   could run it from a hard disk?
	cmp.l	#CACHE+FULLROOM,limit
	blo.s	.hdd
	pea	m_fd(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
.hdd:

	; Build the directory: read each file into the cache, or note
	; where on the floppy it is.
	lea	files(pc),a4		; ASCIIZ names, empty string ends
	movea.l	cache,a3
	lea	srv_end-srv(a3),a3	; directory
	lea	(NFILES+1)*ENTSZ+3(a3),a6
	move.l	a6,d0
	and.w	#$fffc,d0
	movea.l	d0,a6			; data pointer, long aligned
.file:	tst.b	(a4)
	beq	.loaded
	move.l	a4,curname

	move.l	a4,a0			; FAT-style 11 character name
	bsr	make83
	lea	nbuf(pc),a0
	movea.l	a3,a1
	moveq	#10,d0
.nm:	move.b	(a0)+,(a1)+
	dbra	d0,.nm
	clr.b	(a1)			; in RAM

	tst.b	floppy
	beq.s	.ram
	movea.l	a4,a0
	lea	n_intro(pc),a1
	bsr	streq
	beq.s	.ram
	bsr	fdentry			; stays on the floppy
	ifd	HOLIDAY
	tst.l	d0
	bne.s	.none
	endc
	lea	ENTSZ(a3),a3
	bra	.skip

.ram:	clr.w	-(sp)			; Fopen(name, read)
	move.l	a4,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	ifd	HOLIDAY
	bpl.s	.open
.none:	lea	optional(pc),a0		; not there: does it have to be?
	cmpa.l	a0,a4
	blo	err_open
	bra	.skip
.open:
	else
	bmi	err_open
	endc
	move.w	d0,d7			; handle

	move.w	#2,-(sp)		; Fseek(0, h, end) = size
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	d0,d6
	bmi	err_read
	clr.w	-(sp)			; Fseek(0, h, start)
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp

	move.l	a6,d0			; room for it?
	add.l	d6,d0
	cmp.l	limit,d0
	bhi	err_mem

	bsr	readp
	bne	err_read

	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp

	move.l	a6,12(a3)		; entry address and size
	move.l	d6,16(a3)
	lea	ENTSZ(a3),a3
	add.l	d6,a6
	move.l	a6,d0
	addq.l	#3,d0
	and.w	#$fffc,d0
	movea.l	d0,a6

.skip:	tst.b	(a4)+			; next name
	bne.s	.skip
	bra	.file

.loaded:
	clr.b	(a3)			; end of directory

	ifd	HOLIDAY
	; HOLIDAY.DAT was the first file: tell codehook where it is.
	movea.l	cache,a1
	movea.l	srv_end-srv+12(a1),a0
	cmp.l	#'LHOL',(a0)
	bne	err_patch
	move.l	a0,holiday-srv(a1)
	else
	; Point loader 2 (inside the cached INTROPAR.T2) at the server.
	lea	n_intro(pc),a0
	bsr	make83
	lea	nbuf(pc),a2
	movea.l	cache,a3
	lea	srv_end-srv(a3),a3
.fi:	tst.b	(a3)
	beq	err_patch
	movea.l	a2,a0
	movea.l	a3,a1
	moveq	#10,d0
.fc:	cmpm.b	(a0)+,(a1)+
	dbne	d0,.fc
	beq.s	.ff
	lea	ENTSZ(a3),a3
	bra.s	.fi
.ff:	movea.l	12(a3),a0
	add.l	#INTRO_LDR,a0
	lea	sig_ldr2(pc),a1
	bsr	cmp18
	bne	err_patch
	move.w	#$4ef9,(a0)+		; jmp ldr2
	move.l	cache,d0
	add.l	#ldr2-srv,d0
	move.l	d0,(a0)
	endc

	; With DMA sound, load the Amiga samples after the game files, for
	; codehook to patch the game to play them. Without either, the game
	; keeps its own sounds.
	move.w	snd,d0
	btst	#1,d0
	beq	.nosfx
	clr.w	-(sp)			; Fopen(SAMPLES.DAT, read)
	pea	n_sfx(pc)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	tst.l	d0
	bmi	.nosfx			; not there: no samples
	move.w	d0,d7
	move.w	#2,-(sp)		; Fseek(0, h, end) = size
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	d0,d6
	clr.w	-(sp)			; Fseek(0, h, start)
	move.w	d7,-(sp)
	clr.l	-(sp)
	move.w	#$42,-(sp)
	trap	#1
	lea	10(sp),sp
	move.l	a6,d0
	add.l	d6,d0
	cmp.l	limit,d0
	bhi.s	.sfxend			; no room: play without them
	bsr	readp
	bne.s	.sfxend
	cmp.l	#'LSFX',(a6)
	bne.s	.sfxend
	cmp.w	#NSAMPLES,4(a6)
	bne.s	.sfxend
	lea	8(a6),a0		; offset/length pairs
	movea.l	cache,a1
	lea	smp_tab-srv(a1),a1
	lea	smp_prio(pc),a2
	moveq	#NSAMPLES-1,d0
.smp:	move.l	(a0)+,d1		; start, end, priority
	add.l	a6,d1
	ifd	HOLIDAY
	tst.l	(a0)			; the Amiga disks had no water in
	bne.s	.has			;   mind, nor traps, so not all of
	moveq	#0,d1			;   them are there: 0 means it isn't
.has:
	endc
	move.l	d1,(a1)+
	add.l	(a0)+,d1
	move.l	d1,(a1)+
	moveq	#0,d1
	move.b	(a2)+,d1
	move.w	d1,(a1)+
	addq.l	#2,a1
	dbra	d0,.smp
	movea.l	cache,a1
	st	use_sfx-srv(a1)
.sfxend:
	move.w	d7,-(sp)		; Fclose
	move.w	#$3e,-(sp)
	trap	#1
	addq.l	#4,sp
.nosfx:
	cmp.w	#2,mch			; a TT has patches of its own
	bne.s	.nott
	movea.l	cache,a1
	st	use_tt-srv(a1)
.nott:
	; Route the crack's two jumps into the unpacked game through
	; codehook, which makes whichever of those patches are wanted.
	lea	blob+BLOB_TOCODE1(pc),a0
	lea	blob+BLOB_TOCODE2(pc),a1
	cmp.l	#$166,(a0)
	bne.s	.nohook
	cmp.l	#$166,(a1)
	bne.s	.nohook
	move.l	cache,d0
	add.l	#codehook-srv,d0
	move.l	d0,(a0)
	move.l	d0,(a1)
.nohook:
	moveq	#BARW,d0		; fill the bar, loaded or not
	bsr	barto

	; Make the crack's launcher hand over to us instead of to BOOT.
	cmp.l	#$41fa0132,blob+BLOB_LOADS	; lea psygdma(pc),a0
	bne	err_patch
	lea	blob+BLOB_HANDOVER(pc),a0
	cmp.l	#$33fc0134,(a0)
	bne	err_patch
	cmp.l	#$00070a90,4(a0)
	bne	err_patch
	cmp.w	#$4e75,8(a0)
	bne	err_patch
	lea	finish(pc),a1
	move.w	#$4ef9,(a0)+		; jmp finish
	move.l	a1,(a0)+
	move.l	#$4e714e71,(a0)		; nop, nop

	; Do what the crack's launcher does before its cracktro - minus the
	; text, trainer key and level prompt - and join it just after them.
	clr.l	-(sp)			; Super; we never return to user mode,
	move.w	#$20,-(sp)		;   except by quit
	trap	#1
	ifd	HOLIDAY
	addq.l	#6,sp
	bsr	keep
	endc
	lea	$80000,sp
	move.w	#$19,-(sp)		; Dgetdrv, kept where the crack keeps it
	trap	#1
	addq.l	#2,sp
	move.w	d0,$44.w
	clr.w	-(sp)			; Setscreen($78000, $78000, low res)
	pea	$78000
	pea	$78000
	move.w	#5,-(sp)
	trap	#14
	lea	12(sp),sp
	dc.w	$a00a			; hide the mouse
	move.b	#6,$484.w		; conterm, as the crack sets it
	lea	$ffff8240.w,a0		; black, so BOOT fades in from black
	moveq	#15,d0
.pal:	clr.w	(a0)+
	dbra	d0,.pal
	st	$40.w			; trainer off (the crack applies it on 0)
	clr.w	$46.w			; start at the first level
	lea	$80000,sp
	jmp	blob+BLOB_LOADS

; Reached instead of the crack launcher's final rts: BOOT is loaded and
; depacked at $7005A and its address is on the stack. TOS is still intact
; here; BOOT's first load overwrites it.
finish:
	bsr	setup030
	ifd	HOLIDAY
	cmp.l	#$4ef90000,$70a8c	; BOOT's way out, to the intro: see ldr1
	bne.s	.bad
	move.l	cache,$70a8e
	add.l	#codehook-srv,$70a8e
	else
	move.w	#$134,$70a90		; what the crack itself did
	endc
	cmp.l	#$48e7fffe,BOOTLDR
	bne.s	.bad
	cmp.l	#$50f8043e,BOOTLDR+4
	bne.s	.bad
	move.l	d0,-(sp)
	move.w	#$4ef9,BOOTLDR		; loader 1 -> jmp ldr1
	move.l	cache,d0
	add.l	#ldr1-srv,d0
	move.l	d0,BOOTLDR+2
	move.w	#$4ef9,STUB3		; loader 3 -> jmp ldr3
	add.l	#ldr3-ldr1,d0
	move.l	d0,STUB3+2
	move.l	(sp)+,d0
	rts				; into BOOT
.bad:	move.w	#$700,$ffff8240.w	; BOOT is not what we expect
	bra.s	.bad

	ifd	HOLIDAY
; Before anything is changed, put away what quit needs to give the machine
; back to TOS: the hardware's settings, and all the memory below our own,
; which has the vectors, TOS's variables, drivers and accessories. All
; from there up is ours, to where the cache ends, so nothing else the game
; uses needs saving. The copy goes between the top of the game's memory and
; the cache. In a 1MB machine with a lot loaded there may not be the room:
; then kept stays 0, and Quit restarts the machine.
;
; d0 = the supervisor stack Super gave us.
keep:	movea.l	cache,a3
	move.l	d0,old_ssp-srv(a3)
	move.l	a5,d3			; basepage: ours, but Pterm needs it
	add.l	#$100,d3
	move.l	a3,d0
	sub.l	#KEPTMEM,d0
	cmp.l	d3,d0
	blt	.out

	move.w	mch,old_mch-srv(a3)
	cmp.w	#3,mch			; a Falcon's screen has too many
	bne.s	.nof			;   registers: ask what mode it is
	move.w	#-1,-(sp)		; Vsetmode(-1)
	move.w	#88,-(sp)
	trap	#14
	addq.l	#4,sp
	move.w	d0,old_mode-srv(a3)
.nof:
	move.w	sr,-(sp)
	ori.w	#$700,sr
	lea	hwregs(pc),a0		; hardware registers, a byte each
	lea	old_hw-srv(a3),a1
.hw:	move.w	(a0)+,d0
	beq.s	.hwd
	movea.w	d0,a2
	move.b	(a2),(a1)+
	bra.s	.hw
.hwd:	lea	$ffff8240.w,a0		; colours
	lea	old_pal-srv(a3),a1
	moveq	#16-1,d0
.pal:	move.w	(a0)+,(a1)+
	dbra	d0,.pal
	move.b	#7,$ffff8800.w		; sound chip: mixer, and port A
	move.b	$ffff8800.w,old_mix-srv(a3)
	move.b	#14,$ffff8800.w
	move.b	$ffff8800.w,old_port-srv(a3)
	cmp.w	#2,mch
	bne.s	.nott
	move.w	$ffff8262.w,old_ttmode-srv(a3)
	move.b	$fffffa87.w,old_mfp2-srv(a3)
	move.b	$fffffa89.w,old_mfp2+1-srv(a3)
	lea	$ffff8400.w,a0
	bra.s	.big
.nott:	cmp.w	#3,mch
	bne.s	.small
	lea	$ffff9800.w,a0
.big:	lea	KEPTPAL,a1		; a TT's 256 colours, or a Falcon's,
	move.w	#256-1,d0		;   which are twice the size
	cmp.w	#3,mch
	beq.s	.bp
	moveq	#128-1,d0
.bp:	move.l	(a0)+,(a1)+
	dbra	d0,.bp
.small:	tst.b	floppy			; where TOS thinks the head is
	beq.s	.nofd
	move.w	#$82,$ffff8606.w
	move.w	$ffff8604.w,d0
	move.b	d0,old_track-srv(a3)
	move.w	#$80,$ffff8606.w
.nofd:	cmp.w	#30,cpu
	bne.s	.no30
	mc68030
	movec	cacr,d0
	mc68000
	move.l	d0,old_cacr-srv(a3)
	st	is030-srv(a3)
.no30:
	lea	8.w,a0			; an ST's first 8 bytes are ROM
	lea	KEPTMEM,a1
	move.l	d3,d0
	subq.l	#8-3,d0
	lsr.l	#2,d0
	move.l	d0,kept-srv(a3)		; long words of it
.cp:	move.l	(a0)+,(a1)+
	subq.l	#1,d0
	bne.s	.cp
	move.w	(sp)+,sr
.out:	rts
	endc

; A 68030 needs three things before the game takes over. All registers
; preserved. This runs after the last GEMDOS call, so a hard disk driver
; never sees any of it.
;
; TOS keeps the MMU's translation tree in RAM at $700-$7FF: four tables
; of 16 long descriptors, each pointing at the next or mapping a block of
; memory. The game loads over it, and the first address the CPU then has
; to look up sends it through whatever is there instead - which stopped
; a TT dead on the Psygnosis screen. So copy the tree up to the server,
; point its three table pointers at the copy and the CPU at that. Only
; done if the tree is TOS's own; anything else is left alone.
;
; The caches go off: the game patches its own code.
;
; And a TT's second MFP is silenced as BOOT silences the first: its
; vectors are at $140-$17C, which the crack's code is about to overwrite.
setup030:
	movem.l	d0-d2/a0-a2,-(sp)
	cmp.w	#30,cpu
	bne	.out
	mc68030
	lea	mmureg,a0
	pmove	tc,(a0)
	cmp.l	#$80f04445,(a0)		; on, and TOS's 4/4/4 bit tables?
	bne.s	.cache
	pmove	crp,(a0)
	cmp.l	#$700,4(a0)		; TOS's tree?
	bne.s	.cache
	lea	$700.w,a1
	movea.l	cache,a2		; mmutree is the first thing in it
	moveq	#4*16-1,d0
.d:	move.l	(a1)+,d1
	moveq	#3,d2
	and.w	d1,d2
	subq.w	#2,d2			; a table pointer?
	bne.s	.put
	moveq	#-16,d2
	and.l	d1,d2
	sub.l	#$700,d2		; which must stay inside the tree
	cmp.l	#$100,d2
	bhs.s	.cache
	add.l	cache,d1
	sub.l	#$700,d1
.put:	move.l	d1,(a2)+
	dbra	d0,.d
	ifd	HOLIDAY
	movea.l	cache,a2
	move.l	(a0),old_crp-srv(a2)	; for quit
	move.l	4(a0),old_crp+4-srv(a2)
	endc
	move.l	cache,4(a0)
	pmove	(a0),crp		; which also forgets every lookup so far
.cache:	move.l	#$0808,d0		; both caches off and emptied
	movec	d0,cacr
	mc68000
	cmp.w	#2,mch			; TT?
	bne.s	.out
	clr.b	$fffffa87.w		; second MFP: no interrupts
	clr.b	$fffffa89.w
.out:	movem.l	(sp)+,d0-d2/a0-a2
	rts

; Run from a floppy: read how it is laid out, its FAT and its root
; directory, for fdentry, and tell the server what it needs to read it.
; The server times the controller by counting, so a faster machine gets
; more to count: twice for a Mega STE at 16MHz (it boots at 8MHz, but
; this may be run from the desktop), and a 68030 is taken for 16 times an
; ST, which is more than a TT is with its caches off.
fdsetup:
	move.w	drive,-(sp)
	move.w	#7,-(sp)		; Getbpb
	trap	#13
	addq.l	#4,sp
	tst.l	d0
	beq	err_disk
	movea.l	d0,a0
	cmp.w	#512,(a0)		; bytes to a sector
	bne	err_disk
	btst	#0,17(a0)		; 16 bit FAT?
	bne	err_disk
	move.w	2(a0),clsiz		; sectors to a cluster
	move.w	6(a0),rdlen		; sectors of root directory,
	move.w	8(a0),fsiz		;   and of FAT
	move.w	10(a0),fatrec		; where the second FAT starts,
	move.w	12(a0),datrec		;   and cluster 2
	cmp.w	#FATSECS,fsiz
	bhi	err_disk
	cmp.w	#ROOTSECS,rdlen
	bhi	err_disk
	lea	dbuf,a0			; boot sector
	moveq	#0,d0
	moveq	#1,d1
	bsr	rwabs
	lea	fat,a0
	move.w	fatrec,d0
	move.w	fsiz,d1
	bsr	rwabs
	lea	root,a0
	move.w	fatrec,d0
	add.w	fsiz,d0
	move.w	rdlen,d1
	bsr	rwabs
	movea.l	cache,a1
	lea	dbuf,a0
	move.b	$19(a0),d0		; sectors to a track (the boot sector
	lsl.w	#8,d0			;   is Intel's way round)
	move.b	$18(a0),d0
	beq	err_disk
	move.w	d0,fd_spt-srv(a1)
	move.b	$1b(a0),d0		; sides
	lsl.w	#8,d0
	move.b	$1a(a0),d0
	beq	err_disk
	cmp.w	#2,d0
	bhi	err_disk
	move.w	d0,fd_sides-srv(a1)
	moveq	#4,d0			; drive select, as the sound chip's
	tst.w	drive			;   port has it: the other drive's
	beq.s	.a			;   bit set
	moveq	#2,d0
.a:	move.b	d0,fd_sel-srv(a1)
	moveq	#0,d0
	tst.b	mste16
	beq.s	.cpu
	moveq	#1,d0
.cpu:	cmp.w	#20,cpu
	blo.s	.slow
	moveq	#4,d0
.slow:	move.w	fd_pause-srv(a1),d1
	lsl.w	d0,d1
	move.w	d1,fd_pause-srv(a1)
	move.l	fd_wait-srv(a1),d1
	lsl.l	d0,d1
	move.l	d1,fd_wait-srv(a1)
	move.l	fd_poll-srv(a1),d1
	lsl.l	d0,d1
	move.l	d1,fd_poll-srv(a1)
	rts

; Rwabs: d1 sectors from sector d0 of the floppy -> a0.
rwabs:	move.w	drive,-(sp)
	move.w	d0,-(sp)
	move.w	d1,-(sp)
	move.l	a0,-(sp)
	move.w	#2,-(sp)		; read, changed disk or not
	move.w	#4,-(sp)
	trap	#13
	lea	14(sp),sp
	tst.l	d0
	bne	err_disk
	rts

; Directory entry a3, named nbuf, for a file that stays on the floppy:
; where it starts there, and its size. It must be in the root directory
; and in one piece, as the crack's loaders needed it too.
fdentry:
	lea	root,a0
	move.w	rdlen,d0
	lsl.w	#4,d0			; 16 entries to a sector
	subq.w	#1,d0
.e:	tst.b	(a0)			; end of the directory
	ifd	HOLIDAY
	beq.s	.none
	else
	beq	err_open
	endc
	moveq	#$18,d1			; a folder or the disk's name?
	and.b	11(a0),d1
	bne.s	.n
	lea	nbuf(pc),a1
	movea.l	a0,a2
	moveq	#10,d1
.c:	cmpm.b	(a1)+,(a2)+
	dbne	d1,.c
	beq.s	.found
.n:	lea	32(a0),a0
	dbra	d0,.e
	ifd	HOLIDAY
.none:	moveq	#-1,d0			; it isn't there
	rts
	else
	bra	err_open
	endc
.found:	moveq	#0,d2			; first cluster
	move.b	27(a0),d2
	lsl.w	#8,d2
	move.b	26(a0),d2
	cmp.w	#2,d2
	blo	err_open
	moveq	#3,d0			; size
.sz:	lsl.l	#8,d3
	move.b	28(a0,d0.w),d3
	dbra	d0,.sz
	tst.l	d3
	beq	err_open
	move.w	clsiz,d4		; clusters it takes
	mulu	#512,d4
	move.l	d3,d5
	add.l	d4,d5
	subq.l	#1,d5
	divu	d4,d5
	move.w	d2,d6
	bra.s	.lc
.l:	bsr.s	fatnext			; each followed by the next?
	addq.w	#1,d6
	cmp.w	d6,d0
	bne	err_frag
.lc:	subq.w	#1,d5
	bne.s	.l
	move.w	d2,d0			; its first sector
	subq.w	#2,d0
	mulu	clsiz,d0
	moveq	#0,d1
	move.w	datrec,d1
	add.l	d1,d0
	move.l	d0,12(a3)
	move.l	d3,16(a3)
	st	11(a3)			; on the floppy
	ifd	HOLIDAY
	moveq	#0,d0
	endc
	rts

; 12 bit FAT: cluster d6 -> the one after it, d0.
fatnext:
	moveq	#0,d0
	move.w	d6,d0
	mulu	#3,d0
	lsr.l	#1,d0
	lea	fat,a1
	adda.l	d0,a1
	move.b	1(a1),d0
	lsl.w	#8,d0
	move.b	(a1),d0
	btst	#0,d6
	beq.s	.even
	lsr.w	#4,d0
	rts
.even:	and.w	#$fff,d0
	rts

cmp18:	; compare 18 bytes at (a0) with (a1); Z set if equal, a0 kept
	movem.l	a0-a1,-(sp)
	moveq	#17,d0
.c:	cmpm.b	(a0)+,(a1)+
	dbne	d0,.c
	movem.l	(sp)+,a0-a1		; movem does not touch the flags
	rts

streq:	; compare the strings at a0 and a1; Z set if equal, a0-a1 kept
	movem.l	a0-a1,-(sp)
.c:	cmpm.b	(a0)+,(a1)+
	bne.s	.r
	tst.b	-1(a0)
	bne.s	.c
.r:	movem.l	(sp)+,a0-a1
	rts

; Fread d6 bytes from handle d7 to a6, a CHUNK at a time, moving the
; progress bar on for the file's opening and then after each chunk.
; Z set if they all arrived.
readp:	movem.l	d3-d5,-(sp)
	add.l	#PERFILE,done
	bsr.s	bar
	move.l	d6,d4			; bytes left
	move.l	a6,d5			; destination
.r:	move.l	#CHUNK,d3
	cmp.l	d3,d4
	bhs.s	.n
	move.l	d4,d3
.n:	move.l	d5,-(sp)		; Fread(h, d3, d5)
	move.l	d3,-(sp)
	move.w	d7,-(sp)
	move.w	#$3f,-(sp)
	trap	#1
	lea	12(sp),sp
	cmp.l	d3,d0
	bne.s	.x
	add.l	d3,d5
	add.l	d3,done
	bsr.s	bar
	sub.l	d3,d4
	bne.s	.r
.x:	movem.l	(sp)+,d3-d5
	rts

; Progress bar, like TOS 2.06's memory test: a reversed bar that fills
; with dashes. Draw it out to done/total of BARW cells, working in 256
; byte units so that divu can't overflow.
bar:	move.l	total,d1
	lsr.l	#8,d1
	beq.s	.full
	move.l	done,d0
	lsr.l	#8,d0
	mulu	#BARW,d0
	divu	d1,d0
	bvs.s	.full
	cmp.w	#BARW,d0
	bls.s	barto
.full:	moveq	#BARW,d0
barto:	move.l	d3,-(sp)		; draw cells up to d0
	move.w	d0,d3
.d:	cmp.w	drawn,d3
	bls.s	.x
	addq.w	#1,drawn
	pea	m_cell(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	bra.s	.d
.x:	move.l	(sp)+,d3
	rts

getphys:				; phystop and the cookies we go by
	move.l	$42e.w,phys
	clr.w	snd
	clr.w	cpu
	clr.l	mch
	move.l	$5a0.w,d0
	beq.s	.r
	movea.l	d0,a0
.c:	move.l	(a0)+,d0
	beq.s	.r
	move.l	(a0)+,d1
	cmp.l	#'_SND',d0
	bne.s	.cpu
	move.w	d1,snd
.cpu:	cmp.l	#'_CPU',d0
	bne.s	.mch
	move.w	d1,cpu
.mch:	cmp.l	#'_MCH',d0
	bne.s	.c
	move.l	d1,mch
	bra.s	.c
.r:	clr.w	mste16
	cmp.l	#$00010010,mch		; a Mega STE: at 16MHz?
	bne.s	.x
	btst	#1,$ffff8e21.w
	sne	mste16
.x:	rts

err_low:
	lea	m_low(pc),a0
	bra.s	failmsg
err_mem:
	lea	m_mem(pc),a0
	bra.s	failmsg
err_patch:
	lea	m_patch(pc),a0
	bra.s	failmsg
err_disk:
	lea	m_disk(pc),a0
	bra.s	failmsg
err_frag:
	lea	m_frag(pc),a0
	bra.s	failmsg
err_read:
err_open:
	lea	m_open(pc),a0
	move.l	a0,-(sp)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.l	curname,a0
failmsg:	move.l	a0,-(sp)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	pea	m_key(pc)
	move.w	#9,-(sp)
	trap	#1
	addq.l	#6,sp
	move.w	#7,-(sp)		; Crawcin
	trap	#1
	addq.l	#2,sp
	clr.w	-(sp)			; Pterm0
	trap	#1

; ---------------------------------------------------------------------
; File server. Copied to CACHE and run from there once TOS is gone.
; Position independent; the directory follows srv_end.

srv:

; Room for a 68030's MMU translation tree (see setup030). First, because
; its tables must sit on 16 byte boundaries, as CACHE does.
mmutree:
	ds.b	4*16*4

; loader 1 (BOOT): a0 = name, a1 = dest. Matches characters 2-5 of the
; name, upper-cased, against the first four of the directory name -
; which is why the intro is stored as "AIN" and requested as "main".
; All registers preserved.
;
; For the Holiday versions BOOT gets the game instead, and unpacks it: it
; puts the intro where the intro, or INTROPAR.T2 after it, puts the game.
ldr1:	movem.l	d0-d7/a0-a6,-(sp)
	ifd	HOLIDAY
	lea	n_code(pc),a0
	else
	addq.l	#1,a0
	endc
	bsr	key4
	bsr	find4
	bsr	copy
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; loader 2 (INTROPAR.T2): the same, from the first character.
ldr2:	movem.l	d0-d7/a0-a6,-(sp)
	bsr	key4
	bsr	find4
	bsr	copy
	movem.l	(sp)+,d0-d7/a0-a6
	rts

; loader 3 (resident): a0 = name, a1 = dest.
; Returns d0 = 0 and d1 = file size; d2-d7/a0-a6 preserved.
ldr3:	movem.l	d2-d7/a0-a6,-(sp)
	bsr	reqname
	bsr	find11
	bsr	copy
	moveq	#0,d0
	movem.l	(sp)+,d2-d7/a0-a6
	rts

	ifd	HOLIDAY
n_code:	dc.b	"code"
	endc

key4:	moveq	#3,d1			; d0 = four bytes at a0, upper-cased
.k:	lsl.l	#8,d0
	move.b	(a0)+,d0
	dbra	d1,.k
	eori.l	#$20202020,d0
	rts

find4:	lea	srv_end(pc),a2		; a2 = entry whose name starts with d0
.f:	tst.b	(a2)
	beq.s	notfound
	cmp.l	(a2),d0
	beq.s	.ok
	lea	ENTSZ(a2),a2
	bra.s	.f
.ok:	rts

find11:	lea	srv_end(pc),a2		; a2 = entry named nbuf
.f:	tst.b	(a2)
	beq.s	notfound
	lea	nbuf(pc),a3
	movea.l	a2,a4
	moveq	#10,d2
.c:	cmpm.b	(a3)+,(a4)+
	dbne	d2,.c
	beq.s	.ok
	lea	ENTSZ(a2),a2
	bra.s	.f
.ok:	rts

notfound:				; as the originals do: flash forever
	not.w	$ffff8240.w
	bra.s	notfound

copy:	move.l	16(a2),d1		; entry a2 -> a1; d1 = size
	tst.b	11(a2)
	bne.s	fdload			; not in RAM
	movea.l	12(a2),a3
	move.l	d1,d2
	move.w	a1,d3
	btst	#0,d3
	bne.s	.bc			; odd destination: bytes only
	move.l	d2,d3
	lsr.l	#2,d3
	bra.s	.lc
.l:	move.l	(a3)+,(a1)+
.lc:	subq.l	#1,d3
	bcc.s	.l
	moveq	#3,d3
	and.l	d3,d2
	bra.s	.bc
.b:	move.b	(a3)+,(a1)+
.bc:	subq.l	#1,d2
	bcc.s	.b
	rts

; ---------------------------------------------------------------------
; The floppy, when the game was run from one. The
; launcher (fdentry) has found where each file starts and made sure it
; is in one piece, so this only turns sectors counted from the start of
; the disk into tracks, sides and sectors, and reads them.
;
; Entry a2 -> a1, in whole sectors, as the crack's loaders read: up to
; 511 bytes more than the file. d1 = its size, kept.
fdload:	move.l	d1,-(sp)
	st	$43e.w			; flock, as the crack's loaders set it:
					;   TOS's VBL may still be running
	move.l	d1,d6
	add.l	#511,d6
	moveq	#9,d0
	lsr.l	d0,d6			; d6 = sectors to go
	move.l	12(a2),d7		; d7 = the next of them
	move.l	a1,d0
	bclr	#0,d0			; the DMA chip only has even addresses
	movea.l	d0,a4			; a4 = where it goes
.run:	tst.w	d6
	beq.s	.done
	move.l	d7,d0
	divu	fd_spt(pc),d0
	move.l	d0,d5
	swap	d5			; d5 = sector, from 0
	moveq	#0,d2
	move.w	d0,d2
	divu	fd_sides(pc),d2		; d2 = track
	move.l	d2,d3
	swap	d3			; d3 = side
	move.w	fd_spt(pc),d4
	sub.w	d5,d4			; d4 = sectors to read: to the end of
	cmp.w	d6,d4			;   the track, or all there are left
	bls.s	.n
	move.w	d6,d4
.n:	addq.w	#1,d5			; sectors are numbered from 1
	bsr	fdtrack
	moveq	#0,d0
	move.w	d4,d0
	add.l	d0,d7
	sub.w	d4,d6
	lsl.l	#8,d0
	add.l	d0,d0
	adda.l	d0,a4
	bra.s	.run
.done:	move.l	(sp)+,d1
	rts

; d4 sectors from sector d5 of track d2, side d3 -> a4. Whatever goes
; wrong, try again from track 0; a disk that can't be read flashes for
; ever, as it did for the crack's loaders.
fdtrack:
	move.w	#8-1,-(sp)
.try:	bsr	fdselect
	bsr	fdseek
	bne.s	.bad
	bsr	fdread
	beq.s	.ok
.bad:	lea	fd_cur(pc),a0		; the head could be anywhere
	move.w	#-1,(a0)
	subq.w	#1,(sp)
	bpl.s	.try
.dead:	not.w	$ffff8240.w
	bra.s	.dead
.ok:	addq.l	#2,sp
	rts

; Select the drive and side d3: port A of the sound chip, bit 0 the
; side, bits 1 and 2 drives A and B, all 0 for on. The drive stays
; selected afterwards, as the crack's loaders left it.
fdselect:
	move.w	sr,-(sp)
	ori.w	#$700,sr		; the game's music uses the chip too
	move.b	#14,$ffff8800.w
	move.b	$ffff8800.w,d0
	and.b	#$f8,d0
	or.b	fd_sel(pc),d0
	tst.w	d3
	bne.s	.s
	addq.b	#1,d0
.s:	move.b	d0,$ffff8802.w
	move.w	(sp)+,sr
	rts

; Move the head to track d2. Z set if it got there.
fdseek:	lea	fd_cur(pc),a0
	move.w	(a0),d0
	bpl.s	.at
	move.w	#$80,$ffff8606.w	; not known where it is: to track 0
	moveq	#$03,d0			; restore, 3ms a step
	bsr	fdcmd
	bsr	fdwait
	bmi.s	.bad
	clr.w	(a0)
	move.b	#4,fd_settle-fd_cur(a0)
	moveq	#0,d0
.at:	cmp.w	d2,d0
	beq.s	.here
	move.w	#$86,$ffff8606.w	; data register: the track to go to
	move.w	d2,d0
	bsr	fdcmd
	move.w	#$80,$ffff8606.w
	moveq	#$13,d0			; seek, 3ms a step
	bsr	fdcmd
	bsr	fdwait
	bmi.s	.bad
	move.w	d2,(a0)
	move.b	#4,fd_settle-fd_cur(a0)	; the next read gives the head 15ms
.here:	moveq	#0,d0
	rts
.bad:	moveq	#1,d0
	rts

; d0 -> the controller register chosen at $FF8606, with time to take it.
fdcmd:	bsr	fdpause
	move.w	d0,$ffff8604.w
fdpause:
	move.w	d0,-(sp)
	move.w	fd_pause(pc),d0
.p:	dbra	d0,.p
	move.w	(sp)+,d0
	rts

; Wait for the controller to finish a command. -> d0 = its status, or
; mi if it never did.
fdwait:	move.l	fd_wait(pc),d0
.w:	btst	#5,$fffffa01.w
	beq.s	.came
	subq.l	#1,d0
	bne.s	.w
	bsr	fdstop
	moveq	#-1,d0
	rts
.came:	move.w	#$80,$ffff8606.w
	bsr	fdpause
	move.w	$ffff8604.w,d0
	and.w	#$ff,d0
	rts

; Stop whatever the controller is doing.
fdstop:	move.w	#$80,$ffff8606.w
	move.w	#$d0,d0			; force interrupt
	bsr	fdcmd
	bsr	fdpause
	move.w	$ffff8604.w,d0
	rts

; Read d4 sectors from sector d5 of the track under the head -> a4, in
; one command. The controller reads on to the end of the track and then
; spends a second looking for more, so don't wait for it: the DMA chip
; takes no more sectors than it is told to, and when its address gets to
; the end of them, stop the controller. Z set if they were all read.
fdread:	move.l	a4,d0			; DMA address: low, middle, high
	move.b	d0,$ffff860d.w
	lsr.l	#8,d0
	move.b	d0,$ffff860b.w
	lsr.l	#8,d0
	move.b	d0,$ffff8609.w
	move.w	#$84,$ffff8606.w	; sector register
	move.w	d5,d0
	bsr	fdcmd
	move.w	#$90,$ffff8606.w	; empty the DMA chip and set it to
	move.w	#$190,$ffff8606.w	;   read, which leaves its sector
	move.w	#$90,$ffff8606.w	;   count chosen
	move.w	d4,d0
	bsr	fdcmd
	move.w	#$80,$ffff8606.w	; command register
	lea	fd_settle(pc),a0
	moveq	#0,d0
	move.b	(a0),d0
	clr.b	(a0)
	or.w	#$90,d0			; read sectors, one after another
	bsr	fdcmd
	moveq	#0,d0
	move.w	d4,d0
	lsl.l	#8,d0
	add.l	d0,d0
	add.l	a4,d0
	movea.l	d0,a3			; a3 = where they end
	move.l	fd_poll(pc),d1
.poll:	btst	#5,$fffffa01.w
	beq.s	.over			; it stopped by itself
	bsr	fdwhere
	cmp.l	a3,d0
	beq.s	.end
	subq.l	#1,d1
	bne.s	.poll
	bsr	fdstop
.bad:	moveq	#1,d0
	rts
.end:	bsr	fdpause			; time to check the last sector
	bsr	fdpause
	bsr	fdpause
	btst	#5,$fffffa01.w
	beq.s	.over
	bsr	fdstop
	moveq	#0,d0
	rts
.over:	move.w	#$80,$ffff8606.w	; why: a sector it couldn't read, or
	bsr	fdpause			;   the end of the track?
	move.w	$ffff8604.w,d0
	btst	#3,d0			; CRC error
	bne.s	.bad
	bsr	fdwhere
	cmp.l	a3,d0
	bne.s	.bad
	moveq	#0,d0
	rts

; -> d0 = the DMA chip's address.
fdwhere:
	moveq	#$3f,d0			; an ST has 22 bits of it
	and.b	$ffff8609.w,d0
	lsl.l	#8,d0
	move.b	$ffff860b.w,d0
	lsl.l	#8,d0
	move.b	$ffff860d.w,d0
	rts

fd_spt:	dc.w	0			; sectors to a track, set by the launcher,
fd_sides:				;   sides,
	dc.w	0
fd_cur:	dc.w	-1			; the track the head is on, if known
fd_settle:				; 4 after the head has moved, for the
	dc.b	0			;   read command
fd_sel:	dc.b	0			; the drive, for fdselect
; What to count to, at 8MHz; the launcher makes them more for a faster
; machine.
fd_pause:				; 40 microseconds, as the crack's loaders
	dc.w	32			;   gave the controller
fd_wait:				; 8 seconds: a command that never ends
	dc.l	$180000
fd_poll:				; 7 seconds: a read that never ends
	dc.l	$40000

; a0 name -> nbuf, exactly as the crack's loader 3 builds it: up to 11
; characters until a NUL (which pads with spaces) or a dot (which pads
; to 8 and takes the next three bytes as they are), then anything above
; '9' upper-cased. Not 8.3: the game asks for "IntroPart2", meaning
; INTROPAR.T2.
reqname:
	lea	nbuf(pc),a2
	moveq	#10,d1
.c:	move.b	(a0)+,d0
	beq.s	.pad
	cmp.b	#'.',d0
	beq.s	.dot
	move.b	d0,(a2)+
	dbra	d1,.c
	bra.s	.up
.pad:	move.b	#' ',(a2)+
	dbra	d1,.pad
	bra.s	.up
.dot:	subq.w	#3,d1
	bmi.s	.ext
.p2:	move.b	#' ',(a2)+
	dbra	d1,.p2
.ext:	move.b	(a0)+,(a2)+
	move.b	(a0)+,(a2)+
	move.b	(a0)+,(a2)+
.up:	lea	nbuf(pc),a2
	moveq	#10,d1
.u:	cmp.b	#'9',(a2)
	bls.s	.n
	and.b	#$df,(a2)
.n:	addq.l	#1,a2
	dbra	d1,.u
	rts

; ---------------------------------------------------------------------
; Amiga sound effects through STE DMA sound. Patched in only when the
; machine has DMA sound and SAMPLES.DAT loaded.
;
; The ST version is a port of the Amiga code with its sound calls kept:
; every effect goes through one routine at $4918 that plays YM effect
; $68(a5). The ST merged several effects into one number (0 is "Let's
; go", the entrance door and "Oh no" alike), so effects are told apart
; by call site - the return address - rather than by number.

; Reached instead of the crack's hook at $166 once CODE is unpacked at
; $400: make the patches the launcher asked for, then on to $166.
codehook:
	movem.l	d0-d2/a0-a2,-(sp)
	ifd	HOLIDAY
	bsr	dress
	move.l	kept(pc),d0
	beq.s	.reset			; Quit restarts the machine, as dressed
	lea	quit(pc),a0
	move.w	#$4ef9,$440a.w		; Quit was clicked: jmp quit
	move.l	a0,$440c.w
.reset:
	endc
	move.b	use_sfx(pc),d0
	beq.s	.tt
	lea	patches(pc),a2
	bsr.s	patch
.tt:	move.b	use_tt(pc),d0
	beq.s	.go
	lea	ttpatches(pc),a2
	bsr.s	patch
.go:	movem.l	(sp)+,d0-d2/a0-a2
	jmp	$166.w

; Patch list a2: check every patch site, then patch them all. If any
; site differs this isn't the CODE we know; leave it alone.
patch:	movea.l	a2,a0
.chk:	move.l	(a0)+,d0		; address, 0 ends
	beq.s	.apply
	movea.l	d0,a1
	move.w	(a0)+,d1		; length, even
	move.w	d1,d2
	subq.w	#1,d1
.c:	cmpm.b	(a0)+,(a1)+
	dbne	d1,.c
	bne.s	.out
	adda.w	d2,a0			; over the new bytes
	bra.s	.chk
.apply:	movea.l	a2,a0
.a:	move.l	(a0)+,d0
	beq.s	.out
	movea.l	d0,a1
	move.w	(a0)+,d1
	adda.w	d1,a0			; over the old bytes
	subq.w	#1,d1
.w:	move.b	(a0)+,(a1)+
	dbra	d1,.w
	bra.s	.a
.out:	rts

	ifd	HOLIDAY
; HOLIDAY.DAT turns the game into whichever Christmas or Holiday version it
; was made for. It has the new title picture, signs, blinks, text and
; lemmings, and a list of where they go. It is made with the CODE file on
; the same disk, so nothing is checked here.
;
;   'LHOL'
;   list.l	where the list starts, as every offset is, from the 'LHOL'
;
; and in the list, until an address of 0:
;
;   address.l, length.w, bytes		put these there
;   address.l, 0.w, offset.l		put the address of that there
;   address.l, -1.w, offset.l, length.l	copy that there
dress:	movea.l	holiday(pc),a2
	movea.l	4(a2),a0
	adda.l	a2,a0
.n:	move.l	(a0)+,d0
	beq.s	.out
	movea.l	d0,a1
	move.w	(a0)+,d1
	beq.s	.ptr
	bmi.s	.copy
	subq.w	#1,d1
.b:	move.b	(a0)+,(a1)+
	dbra	d1,.b
	bra.s	.n
.ptr:	move.l	(a0)+,d0
	add.l	a2,d0
	move.l	d0,(a1)
	bra.s	.n
.copy:	move.l	(a0)+,d0
	move.l	(a0)+,d1
	move.l	a0,-(sp)
	lea	(a2,d0.l),a0
.c:	move.b	(a0)+,(a1)+
	subq.l	#1,d1
	bne.s	.c
	movea.l	(sp)+,a0
	bra.s	.n
.out:	rts

; Quit, on the menu: put back everything the launcher's keep put away, and
; end the program as if the game had never been there. The game is in
; supervisor mode, and all it has changed is what keep saved, the keyboard
; and the disk drive's head.
quit:	move.w	#$2700,sr
	lea	KEPTPAL,sp
	move.b	use_sfx(pc),d0
	beq.s	.nodma
	clr.b	$ffff8901.w		; DMA sound off
.nodma:	lea	$ffff8800.w,a0
	moveq	#8,d0			; the sound chip's three volumes to 0
.vol:	move.b	d0,(a0)
	clr.b	2(a0)
	addq.b	#1,d0
	cmp.b	#11,d0
	bne.s	.vol
	move.b	#7,(a0)
	move.b	old_mix(pc),2(a0)
	lea	$ffff8240.w,a0		; black, until TOS's screen is back
	moveq	#8-1,d0
.blk:	clr.l	(a0)+
	dbra	d0,.blk
	clr.b	$fffffa07.w
	clr.b	$fffffa09.w

	; Reset the keyboard, which gives TOS its mouse back, and wait for it
	; to say that it has: up to half a second, by the 200Hz timer, which
	; is still counting.
	move.b	#$03,$fffffc00.w
	move.b	#$96,$fffffc00.w
	move.b	#$80,d0
	bsr	.key
	moveq	#$01,d0
	bsr	.key
	moveq	#100,d1
	moveq	#0,d2
.wait:	btst	#0,$fffffc00.w
	beq.s	.none
	moveq	#-2,d0
	and.b	$fffffc02.w,d0
	cmp.b	#$f0,d0			; $F0 or $F1
	beq.s	.keyed
.none:	move.b	$fffffa23.w,d0
	cmp.b	d2,d0
	bls.s	.same			; still counting down
	subq.w	#1,d1
	beq.s	.keyed
.same:	move.b	d0,d2
	bra.s	.wait
.keyed:
	; The disk drive's head goes back to where TOS left it.
	move.w	fd_spt(pc),d0
	beq.s	.nofd
	moveq	#0,d3
	bsr	fdselect
	move.w	#$86,$ffff8606.w	; data register: the track
	moveq	#0,d0
	move.b	old_track(pc),d0
	bsr	fdcmd
	move.w	#$80,$ffff8606.w
	moveq	#$1b,d0			; seek, whether there is a disk or not
	bsr	fdcmd
	bsr	fdwait
.nofd:
	; Memory, and on a 68030 the MMU's tree in it and the caches.
	lea	KEPTMEM,a0
	lea	8.w,a1
	move.l	kept(pc),d0
.mem:	move.l	(a0)+,(a1)+
	subq.l	#1,d0
	bne.s	.mem
	move.b	is030(pc),d0
	beq.s	.no30
	lea	old_crp(pc),a0
	mc68030
	tst.l	(a0)			; 0: it was never moved
	beq.s	.crp
	pmove	(a0),crp
.crp:	move.l	old_cacr(pc),d0
	or.w	#$0808,d0
	movec	d0,cacr
	mc68000
.no30:
	; Hardware.
	move.b	#14,$ffff8800.w
	move.b	old_port(pc),$ffff8802.w
	clr.b	$fffffa0b.w		; nothing waiting for the MFP,
	clr.b	$fffffa0d.w
	clr.b	$fffffa0f.w		;   nor half done
	clr.b	$fffffa11.w
	lea	hwregs(pc),a0
	lea	old_hw(pc),a1
.hw:	move.w	(a0)+,d0
	beq.s	.hwd
	movea.w	d0,a2
	move.b	(a1)+,(a2)
	bra.s	.hw
.hwd:	move.w	old_mch(pc),d3
	cmp.w	#2,d3
	bne.s	.nott
	move.w	old_ttmode(pc),$ffff8262.w
	move.b	old_mfp2(pc),$fffffa87.w
	move.b	old_mfp2+1(pc),$fffffa89.w
.nott:	move.w	#$2300,sr		; TOS is back
	cmp.w	#3,d3
	bne.s	.nof
	move.w	old_mode(pc),-(sp)	; VsetScreen(_v_bas_ad, _v_bas_ad, 3,
	move.w	#3,-(sp)		;   the mode it was in)
	move.l	$44e.w,-(sp)
	move.l	$44e.w,-(sp)
	move.w	#5,-(sp)
	trap	#14
	lea	14(sp),sp
.nof:	lea	old_pal(pc),a0
	lea	$ffff8240.w,a1
	moveq	#8-1,d0
.pal:	move.l	(a0)+,(a1)+
	dbra	d0,.pal
	lea	KEPTPAL,a0
	lea	$ffff8400.w,a1
	moveq	#128-1,d0
	subq.w	#2,d3			; TT
	beq.s	.big
	subq.w	#1,d3			; Falcon
	bne.s	.small
	lea	$ffff9800.w,a1
	move.w	#256-1,d0
.big:	move.l	(a0)+,(a1)+
	dbra	d0,.big
.small:
	; There may be other disks in the drives by now, and TOS, which was
	; not watching, would write to them by the old ones' directories. So
	; have it look for a file on each, telling it that they were changed
	; and then that they can't be read: it forgets what it knew, and
	; starts afresh the next time they are used.
	lea	vectors(pc),a0
	lea	old_vec(pc),a1
.vec:	move.w	(a0)+,d0
	beq.s	.vecd
	movea.w	d0,a2
	move.l	(a2),(a1)+
	lea	vectors(pc),a3
	adda.w	(a0)+,a3
	move.l	a3,(a2)
	bra.s	.vec
.vecd:	lea	n_a(pc),a3
	bsr.s	.look
	lea	n_b(pc),a3
	bsr.s	.look
	lea	vectors(pc),a0
	lea	old_vec(pc),a1
.back:	move.w	(a0)+,d0
	beq.s	.backd
	movea.w	d0,a2
	move.l	(a1)+,(a2)
	addq.l	#2,a0
	bra.s	.back
.backd:
	move.l	old_ssp(pc),-(sp)	; Super: back to user mode
	move.w	#$20,-(sp)
	trap	#1
	addq.l	#6,sp
	pea	n_clear(pc)
	move.w	#9,-(sp)		; Cconws
	trap	#1
	addq.l	#6,sp
	clr.w	-(sp)			; Pterm0
	trap	#1

.key:	btst	#1,$fffffc00.w		; d0 -> the keyboard
	beq.s	.key
	move.b	d0,$fffffc02.w
	rts

.look:	clr.w	-(sp)			; Fopen(a3, read)
	move.l	a3,-(sp)
	move.w	#$3d,-(sp)
	trap	#1
	addq.l	#8,sp
	rts

; What the BIOS says of the floppies meanwhile. Other drives are as ever.
v_bpb:	cmp.w	#2,4(sp)
	bhs.s	.old
	moveq	#0,d0			; can't be read
	rts
.old:	move.l	old_vec(pc),-(sp)
	rts
v_rwabs:
	cmp.w	#2,14(sp)
	bhs.s	.old
	moveq	#-14,d0			; changed
	rts
.old:	move.l	old_vec+4(pc),-(sp)
	rts
v_mediach:
	cmp.w	#2,4(sp)
	bhs.s	.old
	moveq	#2,d0			; changed
	rts
.old:	move.l	old_vec+8(pc),-(sp)
	rts
v_critic:				; no alerts: just the error
	move.w	4(sp),d0
	ext.l	d0
	rts

vectors:
	dc.w	$472,v_bpb-vectors,$476,v_rwabs-vectors
	dc.w	$47e,v_mediach-vectors,$404,v_critic-vectors,0
old_vec:
	ds.l	4

; The registers the game changes that can be read, a byte each: MFP
; interrupts, masks, vectors and timer B; screen address, sync and
; resolution.
hwregs:	dc.w	$fa13,$fa15,$fa17,$fa1b,$8201,$8203,$820a,$8260
	dc.w	$fa07,$fa09,0
old_hw:	ds.b	10
old_pal:
	ds.w	16
old_ssp:
	ds.l	1
old_crp:
	ds.l	2			; 68030: if we moved the MMU's tree
old_cacr:
	ds.l	1
kept:	dc.l	0			; long words at KEPTMEM; 0, nothing is
old_mch:
	ds.w	1			; _MCH cookie's high word: 2 TT, 3 Falcon
old_ttmode:
	ds.w	1
old_mode:
	ds.w	1			; a Falcon's, from Vsetmode
old_mfp2:
	ds.b	2			; a TT's second MFP
old_mix:
	ds.b	1			; sound chip registers 7 and 14
old_port:
	ds.b	1
old_track:
	ds.b	1
is030:	dc.b	0
n_a:	dc.b	"A:\X",0
n_b:	dc.b	"B:\X",0
n_clear:
	dc.b	27,"E",0
	even
	endc

; CODE's "play effect $68(a5)" at $4918, by call site.
hk_sfx:	movem.l	d0-d2/a0-a1,-(sp)
	move.l	20(sp),d0		; return address = call site
	lea	sites(pc),a0
.s:	move.l	(a0)+,d1
	beq.s	.ym
	move.w	(a0)+,d2
	cmp.l	d1,d0
	bne.s	.s
	tst.w	d2
	bpl.s	.play
	bsr.s	traptype		; the trap is in a3
.play:	move.w	d2,d0
	ifd	HOLIDAY
	mulu	#12,d2			; the drowning sound isn't on those
	lea	smp_tab(pc),a0		;   disks: the ST's own then
	tst.l	(a0,d2.w)
	beq.s	.ym
	endc
	bsr.s	playsfx
	movem.l	(sp)+,d0-d2/a0-a1
	rts
.ym:	movem.l	(sp)+,d0-d2/a0-a1	; not one of ours: the ST's own effect
	move.l	d0,-(sp)
	move.w	$68(a5),d0
	jsr	$1529e
	move.l	(sp)+,d0
	rts

; Trap object a3 (a copy of its definition) -> sample d2, by size and
; frame count, which differ between every trap in the five sets.
traptype:
	lea	traps(pc),a0
.t:	move.w	(a0)+,d1		; width, 0 ends
	beq.s	.def
	cmp.w	6(a3),d1
	bne.s	.n
	move.w	(a0),d1			; height
	cmp.w	8(a3),d1
	bne.s	.n
	move.w	2(a0),d1		; frames
	cmp.w	4(a3),d1
	bne.s	.n
	move.w	4(a0),d2
	rts
.n:	addq.l	#6,a0
	bra.s	.t
.def:	moveq	#S_SPLAT,d2		; what the ST played for every trap
	rts

; Play sample d0, unless something more important is still playing.
playsfx:
	movem.l	d0-d1/a0-a1,-(sp)
	lea	smp_tab(pc),a0
	mulu	#12,d0
	adda.l	d0,a0
	ifd	HOLIDAY
	tst.l	(a0)
	beq.s	.out
	endc
	lea	cur_prio(pc),a1
	btst	#0,$ffff8901.w
	beq.s	.go
	move.w	(a1),d1
	cmp.w	8(a0),d1
	bhi.s	.out
.go:	clr.b	$ffff8901.w		; stop, then frame start and end
	move.l	(a0),d1
	move.b	d1,$ffff8907.w
	lsr.l	#8,d1
	move.b	d1,$ffff8905.w
	lsr.w	#8,d1
	move.b	d1,$ffff8903.w
	move.l	4(a0),d1
	move.b	d1,$ffff8913.w
	lsr.l	#8,d1
	move.b	d1,$ffff8911.w
	lsr.w	#8,d1
	move.b	d1,$ffff890f.w
	move.b	#$81,$ffff8921.w	; mono, 12517Hz
	move.b	#1,$ffff8901.w		; play once
	move.w	8(a0),(a1)
.out:	movem.l	(sp)+,d0-d1/a0-a1
	rts

; Effects the ST port left out. Each replaces an instruction it repeats.
hk_water:				; into water: SPLASH (GLUG when drowned)
	move.l	#$20b48,$26(a0)
	move.l	d0,-(sp)
	moveq	#S_SPLASH,d0
	bsr.s	playsfx
	move.l	(sp)+,d0
	rts
hk_fire:				; into fire: FIRE
	move.l	#$21178,$26(a0)
	move.l	d0,-(sp)
	moveq	#S_FIRE,d0
	bsr	playsfx
	move.l	(sp)+,d0
	rts
hk_die:					; replaces "cmp.w #$b0,d1": fallen out
	cmp.w	#$b0,d1			; of the bottom of the level? DIE
	blt.s	.no
	move.l	d0,-(sp)
	moveq	#S_DIE,d0
	bsr	playsfx
	move.l	(sp)+,d0
	addq.l	#4,sp			; no return: on to "lemming gone"
	jmp	$818c
.no:	rts

; Call site (return address) -> sample.
sites:	dc.l	$14f2
	dc.w	S_LETSGO		; frame 15
	dc.l	$1508
	dc.w	S_DOOR			; frame 35, entrance opens
	dc.l	$17ca
	dc.w	S_CHANGEOP		; skill panel
	dc.l	$1fd4
	dc.w	S_CHANGEOP		; skill selected by key
	dc.l	$19d2
	dc.w	S_CHANGEOP		; nuke, first click
	dc.l	$1e2a
	dc.w	S_MOUSEPRE		; skill assigned
	dc.l	$19c6
	dc.w	S_OHNO			; nuke
	dc.l	$8096
	dc.w	S_OHNO			; bomber
	dc.l	$817c
	dc.w	S_EXPLODE
	dc.l	$7b5e
	dc.w	S_SPLAT			; fell too far
	dc.l	$8cbc
	dc.w	S_YIPPEE		; exit
	dc.l	$854a
	dc.w	S_TING			; builder's last bricks
	dc.l	$1f22
	dc.w	S_CHINK			; steel, or a one-way wall
	dc.l	$8ac6
	dc.w	S_GLUG			; drowned
	dc.l	$8c20
	dc.w	S_TRAP
	dc.l	0

; Trap width, height, frames -> sample.
traps:	dc.w	16,21,15,S_SPLAT	; earth: squasher
	dc.w	16,38,17,S_CHAIN	; earth: rope tree
	dc.w	32,42,12,S_TENTON	; earth: ten-ton weight
	dc.w	16,41,37,S_CHAIN	; pillars: rope
	dc.w	16,26,7,S_THUNK		; pillars: spikes, both ways
	dc.w	32,19,25,S_ELECTRIC	; crystal: zapper posts
	dc.w	16,71,8,S_ELECTRIC	; crystal: spheres
	dc.w	32,15,16,S_THUNK	; crystal: floor pad
	dc.w	32,34,15,S_THUD		; fifth set: crusher
	dc.w	0

; CODE patches: address, length, old bytes, new bytes.
patches:
	dc.l	$4918			; play effect -> hk_sfx
	dc.w	6
	dc.w	$2f00,$302d,$0068
	dc.w	$4ef9
rl1:	dc.l	CACHE+(hk_sfx-srv)
	dc.l	$8c12			; trap: not only without music
	dc.w	4
	dc.w	$6700,$affa
	dc.w	$4e71,$4e71
	dc.l	$8ab8			; drowned: likewise
	dc.w	4
	dc.w	$6700,$f6d2
	dc.w	$4e71,$4e71
	dc.l	$8c2a			; into water
	dc.w	8
	dc.w	$217c,$0002,$0b48,$0026
	dc.w	$4eb9
rl2:	dc.l	CACHE+(hk_water-srv)
	dc.w	$4e71
	dc.l	$8c58			; into fire
	dc.w	8
	dc.w	$217c,$0002,$1178,$0026
	dc.w	$4eb9
rl3:	dc.l	CACHE+(hk_fire-srv)
	dc.w	$4e71
	; falling out of the level: "cmp.w #$b0,d1; blt back; bra gone"...
	dc.l	$7a0e
	dc.w	12
	dc.w	$b27c,$00b0,$6d00,$fec8,$6000,$0774
	dc.w	$4eb9
rl4:	dc.l	CACHE+(hk_die-srv)
	dc.w	$6000,$78dc-($7a0e+8),$4e71
	dc.l	$7b1c
	dc.w	12
	dc.w	$b27c,$00b0,$6d00,$fdba,$6000,$0666
	dc.w	$4eb9
rl5:	dc.l	CACHE+(hk_die-srv)
	dc.w	$6000,$78dc-($7b1c+8),$4e71
	dc.l	$8010
	dc.w	12
	dc.w	$b27c,$00b0,$6d00,$f8c6,$6000,$0172
	dc.w	$4eb9
rl6:	dc.l	CACHE+(hk_die-srv)
	dc.w	$6000,$78dc-($8010+8),$4e71
	; ...and "cmp.w #$b0,d1; bge gone"
	dc.l	$7df0
	dc.w	8
	dc.w	$b27c,$00b0,$6c00,$0396
	dc.w	$4eb9
rl7:	dc.l	CACHE+(hk_die-srv)
	dc.w	$4e71
	dc.l	$7e26
	dc.w	8
	dc.w	$b27c,$00b0,$6c00,$0360
	dc.w	$4eb9
rl8:	dc.l	CACHE+(hk_die-srv)
	dc.w	$4e71
	dc.l	$8898
	dc.w	8
	dc.w	$b27c,$00b0,$6c00,$f8ee
	dc.w	$4eb9
rl9:	dc.l	CACHE+(hk_die-srv)
	dc.w	$4e71
	dc.l	0

; CODE patches for a TT: address, length, old bytes, new bytes.
;
; The game keeps the ST's sync mode register ($FF820A) as it found it,
; but only bit 1, 50 or 60Hz: bit 0, which it writes back as 0, is
; external sync. A TT has no bit 1 and TOS sets bit 0 - there, it seems,
; 0 is the external sync - so the picture went as the intro ended and the
; game began. Its VGA picture is 60Hz, which is what the game reads.
ttpatches:
	dc.l	$458			; sync mode to keep: not "and #2" of
	dc.w	4			; the register but 1, as TOS has it
	dc.w	$0200,$0002
	dc.w	$7001,$4e71
	dc.l	$2010			; the 50/60Hz key: does nothing
	dc.w	4
	dc.w	$1038,$820a
	dc.w	$4e75,$4e71
	dc.l	0

use_sfx:	dc.b	0		; set by the launcher: make patches,
use_tt:	dc.b	0			; make ttpatches
	ifd	HOLIDAY
holiday:	dc.l	0		; where HOLIDAY.DAT is
	endc
cur_prio:
	dc.w	0
smp_tab:				; per sample: start.l, end.l, priority.w, pad
	ds.b	NSAMPLES*12		; filled in by the launcher

nbuf:	ds.b	16			; a late dot can run past 11
	even
srv_end:

; ---------------------------------------------------------------------

; DOS filename at a0 -> directory name in nbuf, "NAME    EXT".
make83:	lea	nbuf(pc),a2
	moveq	#10,d1
.sp:	move.b	#' ',(a2)+
	dbra	d1,.sp
	lea	nbuf(pc),a2
	moveq	#7,d1
.n:	move.b	(a0)+,d0
	beq.s	.done
	cmp.b	#'.',d0
	beq.s	.ext
	bsr	.up
	move.b	d0,(a2)+
	dbra	d1,.n
.skp:	move.b	(a0)+,d0		; over-long name: skip to the dot
	beq.s	.done
	cmp.b	#'.',d0
	bne.s	.skp
.ext:	lea	nbuf+8(pc),a2
	moveq	#2,d1
.e:	move.b	(a0)+,d0
	beq.s	.done
	bsr	.up
	move.b	d0,(a2)+
	dbra	d1,.e
.done:	rts
.up:	cmp.b	#'a',d0
	blo.s	.r
	cmp.b	#'z',d0
	bhi.s	.r
	sub.b	#$20,d0
.r:	rts

sig_ldr2:
	dc.b	$48,$e7,$ff,$fe,$50,$f8,$04,$3e,$34,$7c,$86,$06
	dc.b	$47,$fa,$01,$f6,$4e,$71

	ifd	HOLIDAY
n_intro:	; what has to be in RAM here
	dc.b	"HOLIDAY.DAT",0
	else
n_intro:
	dc.b	"INTROPAR.T2",0
	endc
n_sfx:	dc.b	"SAMPLES.DAT",0
n_all:	dc.b	"*.*",0
	ifd	HOLIDAY
n_top:	dc.b	"\",0
	endc

; Sample priorities: a new sample replaces the one playing unless that
; one matters more. Clicks and builder/steel ticks don't cut off speech.
smp_prio:
	dc.b	2,1,1,2,2,2,2,2,2,2	; CHAIN CHANGEOP CHINK DIE DOOR ELECTRIC
					; EXPLODE FIRE GLUG LETSGO
	dc.b	1,2,2,2,2,2,2,1,2	; MOUSEPRE OHNO SPLASH SPLAT TENTON THUD
					; THUNK TING YIPPEE
	even

banner:
	ifd	HOLIDAY
	dc.b	27,"E","Holiday Lemmings (STE Enhanced)",13,10
	else
	dc.b	27,"E","Lemmings (STE Enhanced)",13,10
	endc
	dc.b	"neilrackett.com/atarist",13,10,13,10
	dc.b	"Loading game files into RAM...",13,10,0
m_bar:	dc.b	27,"f",27,"j",27,"p"	; cursor off and saved, the empty bar,
	dcb.b	BARW,' '		; then back to its start
	dc.b	27,"q",27,"k",0
m_cell:	dc.b	27,"p-",27,"q",0
m_fd:	dc.b	27,"j",13,10,13,10		; below the bar, then back to
	dc.b	"Copy me to your HDD, I load faster!"	; it (TOS forgets a saved
	dc.b	27,"k",0				; cursor once restored)
; Errors start where m_fd goes, clearing it.
m_low:	dc.b	13,10,13,10,27,"K","Too little free low memory: remove some",13,10
	dc.b	"AUTO programs or accessories.",13,10,0
m_mem:	dc.b	13,10,13,10,27,"K","Not enough memory: this version needs",13,10
	dc.b	"2MB, or 1MB when run from its floppy.",13,10,0
m_disk:	dc.b	13,10,13,10,27,"K","Could not read how this floppy is",13,10
	dc.b	"laid out.",13,10,0
m_frag:	dc.b	13,10,13,10,27,"K","The game's files are in pieces on",13,10
	dc.b	"this floppy: copy them to a newly",13,10
	dc.b	"formatted one.",13,10,0
m_patch:
	dc.b	13,10,13,10,27,"K","Unexpected game files - is this the",13,10
	dc.b	"Replicants / ST Amigos version?",13,10,0
m_open:	dc.b	13,10,13,10,27,"K","Could not read file: ",0
m_key:	dc.b	13,10,"Press a key.",13,10,0

	ifd	HOLIDAY
; Every file these versions can ask for, HOLIDAY.DAT first. There are as
; many levels as the Amiga disks they came from had, up to 72, four to a
; file, and those from 1991 use another set of scenery as well. The
; tunes are those disks' too.
files:
	dc.b	"HOLIDAY.DAT",0,"BOOT",0,"PSYGDMA.IMG",0,"CODE",0
	dc.b	"LEVELDAT.A",0,"ODDTABLE",0,"GROUND3",0,"OBJECTS3",0
	dc.b	"ENDPIC.IMG",0,"ENDSAMPL.E",0
optional:
	dc.b	"RUDI",0,"JB",0,"KW",0,"TUNE1",0,"TUNE2",0,"TUNE3",0
	dc.b	"GROUND1",0,"OBJECTS1",0
	dc.b	"LEVEL000",0,"LEVEL001",0,"LEVEL002",0,"LEVEL003",0
	dc.b	"LEVEL004",0,"LEVEL005",0,"LEVEL006",0,"LEVEL007",0
	dc.b	"LEVEL008",0,"LEVEL009",0,"LEVEL010",0,"LEVEL011",0
	dc.b	"LEVEL012",0,"LEVEL013",0,"LEVEL014",0,"LEVEL015",0
	dc.b	"LEVEL016",0,"LEVEL017",0
	dc.b	0
NFILES		equ	36
	else
; Every file the game can ask for, in the floppy's directory order.
files:
	dc.b	"AIN",0,"BOOT",0,"INTROPAR.T2",0,"PSYGDMA.IMG",0,"CODE",0
	dc.b	"GROUND1",0,"GROUND2",0,"GROUND3",0,"GROUND4",0,"GROUND5",0
	dc.b	"LEVEL000",0,"LEVEL001",0,"LEVEL002",0,"LEVEL003",0
	dc.b	"LEVEL004",0,"LEVEL005",0,"LEVEL006",0,"LEVEL007",0
	dc.b	"LEVEL008",0,"LEVEL009",0,"LEVEL010",0,"LEVEL011",0
	dc.b	"LEVEL012",0,"LEVEL013",0,"LEVEL014",0,"LEVEL015",0
	dc.b	"LEVEL016",0,"LEVEL017",0,"LEVEL018",0,"LEVEL019",0
	dc.b	"LEVEL020",0,"LEVEL021",0,"LEVEL022",0,"LEVEL023",0
	dc.b	"LEVEL024",0
	dc.b	"OBJECTS1",0,"OBJECTS2",0,"OBJECTS3",0,"OBJECTS4",0
	dc.b	"OBJECTS5",0
	dc.b	"AWESOME",0,"BEAST1",0,"BEAST2",0,"CANCAN",0,"DOGGIE",0
	dc.b	"ENDPIC.IMG",0,"ENDSAMPL.E",0
	dc.b	"LEMMING1",0,"LEMMING2",0,"LEMMING3",0
	dc.b	"LEVELDAT.A",0,"MENACE",0,"MOUNTAIN",0,"ODDTABLE",0
	dc.b	"SPECIAL0",0,"SPECIAL1",0,"SPECIAL2",0,"SPECIAL3",0
	dc.b	"TENLEM",0,"TIM1",0,"TIM10",0,"TIM2",0,"TIM3",0,"TIM4",0
	dc.b	"TIM5",0,"TIM6",0,"TIM7",0,"TIM8",0,"TIM9",0
	dc.b	0
NFILES		equ	69
	endc
	even

; What the cache holds when the rest stays on the floppy.
fdfiles:
	ifd	HOLIDAY
	dc.b	"HOLIDAY.DAT",0
	else
	dc.b	"INTROPAR.T2",0
	endc
	dc.b	0
	even

; Where the server's patches have an address in the cache, from srv.
relocs:	dc.w	rl1-srv,rl2-srv,rl3-srv,rl4-srv,rl5-srv,rl6-srv,rl7-srv,rl8-srv,rl9-srv,0

; The crack's own launcher, unpacked from its LEMMINGS.PRG (Automation
; 2.5r): cracktro, trainer and level prompt (all skipped), then the
; GEMDOS loads of PSYGDMA.IMG and BOOT and the crack's patches to the
; game, which we still need. Position independent.
;
; It isn't ours, so it is left out: the web page finds the marker and puts
; the launcher from the user's own disk there.
blob:
	dc.b	"CRACK LAUNCHER GOES HERE"
	dcb.b	BLOBSIZE-(*-blob),0
	even

	section	bss
snd:	ds.w	1			; _SND cookie; bit 1 = DMA sound
cpu:	ds.w	1			; _CPU cookie: 0 to 60
mch:	ds.l	1			; _MCH cookie; high word 2 = TT
mste16:	ds.w	1			; set: a Mega STE running at 16MHz
mmureg:	ds.l	2			; an MMU register, read or to write
phys:	ds.l	1
limit:	ds.l	1
cache:	ds.l	1			; where the server and the files go
names:	ds.l	1			; names of the files to read into it
drive:	ds.w	1			; the drive we were run from
floppy:	ds.w	1			; set: it is a floppy, and the other
					;   files stay on it
clsiz:	ds.w	1			; that disk, from Getbpb
rdlen:	ds.w	1
fsiz:	ds.w	1
fatrec:	ds.w	1
datrec:	ds.w	1
dbuf:	ds.b	512			; its boot sector,
fat:	ds.b	FATSECS*512		;   FAT
root:	ds.b	ROOTSECS*512		;   and root directory
total:	ds.l	1			; bytes to load, for the progress bar
done:	ds.l	1			; bytes loaded
drawn:	ds.w	1			; progress bar cells drawn
curname:
	ds.l	1
	ds.b	2048
mystack:
