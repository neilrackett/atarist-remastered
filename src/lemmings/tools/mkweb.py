#!/usr/bin/env python3
# Copyright (C) 2026 Neil Rackett

"""Put the web page's launcher in a script, so that the page can load it
even when it is opened straight from a folder.

    mkweb.py NAME PRG OUT
"""
import base64
import sys

name, prg, out = sys.argv[1:4]
with open(prg, "rb") as f:
    data = base64.b64encode(f.read()).decode()
with open(out, "w") as f:
    f.write("// Copyright (C) 2026 Neil Rackett\n\n")
    f.write(f'Remastered.data.{name} = "{data}";\n')
