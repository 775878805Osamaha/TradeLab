#!/usr/bin/env python3
"""Verify the capture is an exact original-byte prefix plus ONLY the approved log block."""
from pathlib import Path
import hashlib
import re
import difflib
root = Path(__file__).resolve().parents[2]
original = (root / "flutter_app/test/fixtures/pine/ahv10.pine").read_bytes()
capture = (root / "docs/references/ahv10_capture.pine").read_bytes()
suffix = "\n\nif barstate.isconfirmed\n    log.info(\"AHV10_CAPTURE_V1|\" + str.tostring(time) + \"|\" + str.tostring(open, \"#.################\") + \"|\" + str.tostring(high, \"#.################\") + \"|\" + str.tostring(low, \"#.################\") + \"|\" + str.tostring(close, \"#.################\") + \"|\" + str.tostring(volume, \"#.################\") + \"|\" + str.tostring(haO, \"#.################\") + \"|\" + str.tostring(haH, \"#.################\") + \"|\" + str.tostring(haL, \"#.################\") + \"|\" + str.tostring(haC, \"#.################\") + \"|\" + str.tostring(trendDir) + \"|\" + str.tostring(trendAge) + \"|\" + str.tostring(armed) + \"|\" + str.tostring(zoneDir) + \"|\" + str.tostring(zoneTop, \"#.################\") + \"|\" + str.tostring(zoneBottom, \"#.################\") + \"|\" + str.tostring(stopLevel, \"#.################\") + \"|\" + str.tostring(bullModel) + \"|\" + str.tostring(bearModel) + \"|\" + str.tostring(setupBull) + \"|\" + str.tostring(setupBear) + \"|\" + str.tostring(buy) + \"|\" + str.tostring(sell) + \"|\" + str.tostring(curStop, \"#.################\") + \"|\" + str.tostring(targetLine, \"#.################\") + \"|\" + str.tostring(strategy.position_size, \"#.################\") + \"|\" + str.tostring(strategy.closedtrades))\n".encode("utf-8")
assert hashlib.sha256(original).hexdigest() == "c56228d7c374848392823d0ab7be18fae31c64871b734f5cb576d75d06e504c7", "Original SHA-256 changed"
assert capture == original + suffix, "Original changed or unexpected append"
last = capture.decode().splitlines()[-1]
assert last.count("(") == last.count(")") == 28
assert last.count("str.tostring(") == 27
print("AHV10_CAPTURE_FIELDS", 27, "AHV10_CAPTURE_LOG_PARENS", 28, 28)
visual = re.compile(r"\b(?:plot\w*|hline|fill|bgcolor|table\.\w+)\s*\(")
calls = [(i, line) for i, line in enumerate(capture.decode().splitlines(), 1)
         if not line.lstrip().startswith("//") and visual.search(line)]
assert all(line == line.lstrip() for _, line in calls), "Visual call in local scope"
assert len(calls) == 52
print("AHV10_CAPTURE_SCOPE", len(calls), "global visual lines")
print("AHV10_ORIGINAL_SHA256", hashlib.sha256(original).hexdigest())
print("AHV10_CAPTURE_SHA256", hashlib.sha256(capture).hexdigest())
print("".join(difflib.unified_diff(original.decode().splitlines(keepends=True),
      capture.decode().splitlines(keepends=True), fromfile="ahv10.pine", tofile="ahv10_capture.pine")))
