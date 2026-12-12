"""Rebuild the test-only OFL font from the pinned Debian Noto Sans input."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

INPUT_SHA256 = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
ARABIC_SHA256 = "504d7407d86875acf7d04dfaa0fd7524d0b8797723bc4aa18022f29db25b0b6e"

def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--arabic", action="store_true")
    args = parser.parse_args()
    family = "TradeLab Witness Arabic" if args.arabic else "TradeLab Witness Sans"
    identity = family.replace(" ", "")
    expected = ARABIC_SHA256 if args.arabic else INPUT_SHA256
    if sha256(args.input.read_bytes()).hexdigest() != expected:
        raise SystemExit("Input is not the pinned Noto Sans source font")
    options = subset.Options()
    options.recalc_timestamp = False
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    font = TTFont(args.input, recalcTimestamp=False)
    subsetter = subset.Subsetter(options=options)
    chars = [*range(32, 127), 160, 183, 8230]
    if args.arabic:
        chars.extend(map(ord, "السعرالوقتصلاأم١٢٣٤٥٦٧٨٩٠٫٪\u200c\u200d"))
    subsetter.populate(unicodes=chars)
    subsetter.subset(font)
    # The subsetting changes the original OFL font; use a new family name,
    # compatible/full/Postscript names, and a unique font identity.
    names = {1: family, 2: "Regular", 3: family + " 1.0", 4: family,
             6: identity + "-Regular", 16: family, 17: "Regular",
             18: family, 20: identity, 21: family, 22: "Regular", 25: identity}
    for record in list(font["name"].names):
        if record.nameID in names:
            font["name"].setName(names[record.nameID], record.nameID,
                                 record.platformID, record.platEncID, record.langID)
    font.save(args.output)

if __name__ == "__main__":
    main()
