#!/usr/bin/env python3
"""Lexical integrity gate for the repository's Pine reference scripts.

Not a TradingView compiler. The references use one-line strings and global
visual calls. Indented visual calls are intentionally rejected by project policy.
"""
from pathlib import Path
import re

VISUAL = re.compile(r"\b(?:plot\w*|hline|fill|bgcolor|table\s*\.\s*\w+)\s*\(")
PAIRS = {")": "(", "]": "[", "}": "{"}


def verify_text(source, name="<source>"):
    stack = []
    for number, line in enumerate(source.split("\n"), 1):
        masked = []
        quote = None
        escaped = False
        for index, ch in enumerate(line):
            col = index + 1
            if quote is not None:
                masked.append(" ")
                if escaped:
                    escaped = False
                elif ch == "\\":
                    escaped = True
                elif ch == quote:
                    quote = None
                continue
            if ch == "/" and line[index:index+2] == "//":
                break
            if ch in ("'", '"'):
                quote = ch
                masked.append(" ")
                continue
            if ord(ch) > 127 or (ord(ch) < 32 and ch not in "\t\r"):
                raise ValueError(f"{name}:{number}:{col}: invalid code character U+{ord(ch):04X}")
            masked.append(ch)
            if ch in "([{":
                stack.append((ch, number, col))
            elif ch in PAIRS:
                if not stack or stack[-1][0] != PAIRS[ch]:
                    raise ValueError(f"{name}:{number}:{col}: unmatched {ch}")
                stack.pop()
        if quote is not None:
            raise ValueError(f"{name}:{number}: unclosed string quote")
        code = "".join(masked)
        # Reference convention: all visual calls start on global-scope lines.
        if line.startswith((" ", "\t")) and VISUAL.search(code):
            raise ValueError(f"{name}:{number}: visual call outside global scope")
    if stack:
        ch, number, col = stack[-1]
        raise ValueError(f"{name}:{number}:{col}: unclosed {ch}")


def main():
    root = Path(__file__).resolve().parents[2]
    files = sorted((root / "docs/references").glob("*.pine"))
    if not files:
        raise SystemExit("No Pine reference files found")
    for path in files:
        try:
            verify_text(path.read_bytes().decode("utf-8"), str(path.relative_to(root)))
        except ValueError as error:
            raise SystemExit(str(error)) from error
        print(f"PINE_REFERENCE_OK {path.name}")
    print(f"PINE_REFERENCE_COUNT {len(files)}")


if __name__ == "__main__":
    main()
