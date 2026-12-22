# Copyright (C) 2026 Neil Rackett

# Builds the launchers that the web page puts in Lemmings and in Holiday
# Lemmings, both from lemmhd.s.
#
#   make          rebuild ../../docs/lemmings/launcher.js and
#                 ../../docs/holiday-lemmings/launcher.js
#   make clean    remove build/
#
# Needs stcmd (atarist-toolkit-docker) for vasm, and Python 3, but none of
# the game's own files.

WEB     := ../../docs/lemmings/launcher.js
HOLIDAY := ../../docs/holiday-lemmings/launcher.js

# stcmd mounts the working folder at /tmp in the container
VASM := STCMD_NO_TTY=1 STCMD_QUIET=1 ST_WORKING_FOLDER="$(CURDIR)" \
        stcmd vasmm68k_mot -Ftos -nosym -m68000 -quiet

.PHONY: web clean

web: $(WEB) $(HOLIDAY)

$(WEB): lemmhd.s tools/mkweb.py
	mkdir -p build
	$(VASM) -o /tmp/build/launcher.prg /tmp/lemmhd.s
	python3 tools/mkweb.py lemmings build/launcher.prg $@

# The same for the Christmas and Holiday versions, whose levels and
# pictures the page takes from the Amiga disks.
$(HOLIDAY): lemmhd.s tools/mkweb.py
	mkdir -p build
	$(VASM) -DHOLIDAY -o /tmp/build/holiday-launcher.prg /tmp/lemmhd.s
	python3 tools/mkweb.py holidayLemmings build/holiday-launcher.prg $@

clean:
	rm -rf build
