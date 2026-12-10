"""Rebuild the test-only OFL font from the pinned Debian Noto Sans input."""
from argparse import ArgumentParser
from hashlib import sha256
from pathlib import Path

from fontTools import subset
from fontTools.ttLib import TTFont

INPUT_SHA256 = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
FAMILY = "TradeLab Witness Sans"

def main():
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    if sha256(args.input.read_bytes()).hexdigest() != INPUT_SHA256:
        raise SystemExit("Input is not the pinned Noto Sans source font")
    options = subset.Options()
    options.recalc_timestamp = False
    options.name_IDs = ["*"]
    options.name_languages = ["*"]
    font = TTFont(args.input, recalcTimestamp=False)
    subsetter = subset.Subsetter(options=options)
    subsetter.populate(unicodes=[*range(32, 127), 160, 183, 8230])
    subsetter.subset(font)
    # The subsetting changes the original OFL font; use a new family name,
    # compatible/full/Postscript names, and a unique font identity.
    names = {1: FAMILY, 2: "Regular", 3: FAMILY + " 1.0", 4: FAMILY,
             6: "TradeLabWitnessSans-Regular", 16: FAMILY, 17: "Regular",
             18: FAMILY, 20: "TradeLabWitnessSans", 21: FAMILY, 22: "Regular",
             25: "TradeLabWitnessSans"}
    for record in list(font["name"].names):
        if record.nameID in names:
            font["name"].setName(names[record.nameID], record.nameID,
                                 record.platformID, record.platEncID, record.langID)
    font.save(args.output)

if __name__ == "__main__":
    main()
