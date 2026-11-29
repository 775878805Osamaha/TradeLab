#!/usr/bin/env python3
"""Verify the capture is an exact original-byte prefix plus ONLY the approved log block."""
from pathlib import Path
import hashlib
import re
import difflib
root = Path(__file__).resolve().parents[2]
original = (root / "flutter_app/test/fixtures/pine/ahv10.pine").read_bytes()
capture = (root / "docs/references/ahv10_capture.pine").read_bytes()
suffix = "\n\nif barstate.isconfirmed\n    log.info(\"AHV10_CAPTURE_V1|{0}|{1}|{2}|{3}|{4}|{5}|{6}|{7}|{8}|{9}|{10}|{11}|{12}|{13}|{14}|{15}|{16}|{17}|{18}|{19}|{20}|{21}\", time, haO, haH, haL, haC, trendDir, trendAge, armed, zoneDir, zoneTop, zoneBottom, stopLevel, bullModel, bearModel, setupBull, setupBear, buy, sell, curStop, targetLine, strategy.position_size, strategy.closedtrades)\n".encode("utf-8")
assert capture == original + suffix, "Original changed or unexpected append"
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
