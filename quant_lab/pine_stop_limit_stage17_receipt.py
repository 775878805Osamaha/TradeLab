"""Verify the historical on-close, unarmed Stop-Limit amendment profile."""
from argparse import ArgumentParser
from decimal import Decimal as D
import json
from pathlib import Path

from pine_stop_amendment_stage16_receipt import compare_stop_probe


PROBE = Path(__file__).with_name("pine_stop_limit_stage17_probe.pine")


def compare(market, native):
    return compare_stop_probe(
        market, native, probe=PROBE, tag="OMXSTOPLIMIT17",
        expected_fills=[
            ("L17", D("1.25"), 0, 3, "intrabar"), ("L17", D("1.25"), 4, 4, "close"),
            ("S17", D("1.25"), 7, 9, "intrabar"), ("S17", D("1.25"), 10, 10, "close")],
        scope="historical single-entry, fixed qty, on-close Stop-Limit unarmed amendment and cancel",
    )


if __name__ == "__main__":
    parser = ArgumentParser(description=__doc__)
    parser.add_argument("market", type=Path)
    parser.add_argument("native", type=Path)
    opts = parser.parse_args()
    result = compare(opts.market.read_bytes(), opts.native.read_bytes())
    print(json.dumps(result, indent=2, default=str))
    raise SystemExit(not result["passes"])
