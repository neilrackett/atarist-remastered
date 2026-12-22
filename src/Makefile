# Copyright (C) 2026 Neil Rackett

# Rebuilds the scripts in ../docs that have the new Atari code in them, after
# a change to their sources here. Each game has its own Makefile too, which
# says what it needs.
#
#   make              rebuild the scripts whose sources have changed
#   make lemmings     only that game's: or lemmings2, or simcity
#   make -k           all that can be, if you don't have every game's files
#   make clean        remove what the builds made on the way
#
# They are checked in, so the page itself needs no build.

GAMES := lemmings lemmings2 simcity

.PHONY: web clean $(GAMES)

web: $(GAMES)

$(GAMES):
	$(MAKE) -C $@

clean:
	rm -rf */build
