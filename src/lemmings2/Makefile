# Copyright (C) 2026 Neil Rackett

# Builds LEMMING2.PRG, which starts Lemmings 2 and on a TT plays the levels
# in TT medium (640x480), for the web page to put with the user's own copy
# of the game.
#
#   make          rebuild ../../docs/lemmings2/launcher.js
#   make check    prove the lifted routines assemble back to the game's
#   make clean    remove build/
#
# Needs stcmd (atarist-toolkit-docker) for vasm, Python 3 with capstone
# (pip3 install capstone), and L2RD, the game's disk from PP's hard disk
# version, in disk/, which isn't in the repo.

WEB   := ../../docs/lemmings2/launcher.js
DISK  := disk/L2RD
TOOLS := tools/mktt.py tools/lift68k.py tools/l2disk.py

# stcmd mounts the working folder at /tmp in the container
VASM := STCMD_NO_TTY=1 STCMD_QUIET=1 ST_WORKING_FOLDER="$(CURDIR)" \
        stcmd vasmm68k_mot -quiet -I/tmp/build

.PHONY: web check clean

web: $(WEB)

# The game's drawing routines, changed for a 640 pixel wide screen, and
# the list of where the game is patched: both made from the game on L2RD
build/tt_lifted.s: $(TOOLS) $(DISK)
	python3 tools/mktt.py $(DISK) build

build/tt_sites.s: build/tt_lifted.s ;

# The TT code, to run at a fixed address. -no-opt: the lifted routines
# have jump tables that count on each instruction's size.
build/tt.bin: tt.s build/tt_lifted.s build/tt_sites.s
	$(VASM) -Fbin -no-opt -m68030 -o /tmp/$@ /tmp/tt.s

build/LEMMING2.PRG: lemm2tt.s build/tt.bin
	$(VASM) -Ftos -nosym -m68000 -o /tmp/$@ /tmp/lemm2tt.s

# Without the game's code: the page copies that from the user's L2RD
$(WEB): build/LEMMING2.PRG tools/mkweb.py tools/l2disk.py $(DISK)
	python3 tools/mkweb.py $(DISK) build/LEMMING2.PRG $@

# Each lifted routine, unchanged, must assemble to the bytes it came from
check: $(TOOLS) $(DISK)
	python3 tools/mktt.py --check-sources $(DISK) build
	for s in build/check_*.s; do \
	    $(VASM) -Fbin -no-opt -m68000 -o /tmp/$${s%.s}.bin /tmp/$$s || exit 1; \
	done
	python3 tools/mktt.py --check $(DISK) build

clean:
	rm -rf build
