#!/usr/bin/env python3
"""Plain-English check of the war-room sprites. Run: python3 -I warroom/test-sprites.py"""
import importlib.util, os, sys
from pathlib import Path
from tempfile import TemporaryDirectory
from unittest.mock import patch

HERE = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location("console", os.path.join(HERE, "warroom-console.py"))
c = importlib.util.module_from_spec(spec); spec.loader.exec_module(c)

fails = 0
def check(text, ok):
    global fails
    print(("YES  " if ok else "NO   ") + text)
    fails += 0 if ok else 1

check("every sprite is exactly 5 characters wide, plain ASCII",
      all(len(s) == 5 and s.isascii() for s in list(c.SPRITES.values()) + [c.DEFAULT_SPRITE]))
check("no two speakers share a sprite", len(set(c.SPRITES.values())) == len(c.SPRITES))
check("the owner's line gets the owner sprite after the time",
      c.add_sprite(f"[21:40] {c.OWNER}: hi") == f"[21:40] {c.SPRITES[c.OWNER.lower()]} {c.OWNER}: hi")
up = c.BUILDER.upper()
check("a speaker name in capitals still gets their sprite and colour, name kept as written",
      c.add_sprite(f"[21:41] {up}: ok") == f"[21:41] {c.SPRITES[c.BUILDER.lower()]} {up}: ok"
      and c.color_for_line(f"[21:41] {up}: ok") == 3)
check("an unknown speaker gets the default face, not a crash",
      c.add_sprite("[10:00] Someone New: hello") == "[10:00] " + c.DEFAULT_SPRITE + " Someone New: hello")
check("a speaker with a digit is recognized and gets the default face",
      c.speaker_of("[10:00] Agent2: hi") == "agent2"
      and c.add_sprite("[10:00] Agent2: hi") == "[10:00] " + c.DEFAULT_SPRITE + " Agent2: hi")
check("an underscore is part of a speaker name, not of the message",
      c.speaker_of("[10:00] Bot_1: Someone Else: hi") == "bot_1")
check("a line with no speaker is left exactly as it is", c.add_sprite("plain text") == "plain text")
check("a later 'Name:' inside the message does not change the speaker",
      c.speaker_of(f"[21:41] {c.BUILDER}: {c.OWNER}: thanks") == c.BUILDER.lower())
with TemporaryDirectory() as tmp:
    for name, exit_code, expected in (("success", 0, True), ("failure", 1, False),
                                      ("missing", None, False)):
        helper = Path(tmp) / name
        if exit_code is not None:
            helper.write_text(f"#!/bin/sh\nexit {exit_code}\n", encoding="utf-8")
            helper.chmod(0o700)
        with patch.object(c, "POST_SH", str(helper)):
            check(f"posting with the {name} helper returns {expected}",
                  c.post_message("a test message") is expected)

print(f"\n{'ALL CHECKS PASS' if not fails else str(fails) + ' CHECK(S) FAILED'}")
sys.exit(1 if fails else 0)
