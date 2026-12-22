# Copyright (C) 2026 Neil Rackett

# Builds the patches that the web page puts in SimCity, to run it in any
# screen mode with 16 or more colours and at least 320x200 pixels.
#
#   make          rebuild ../../docs/simcity/patches.js
#
# Needs Python 3 and disk/simcity.st, an image of the game's disk, which
# isn't in the repo.

WEB   := ../../docs/simcity/patches.js
IMAGE := disk/simcity.st

.PHONY: web

web: $(WEB)

$(WEB): $(IMAGE) $(wildcard tools/*.py)
	python3 tools/build.py $(IMAGE) $@
