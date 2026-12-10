"""Check cumulative drawdown at every confirmed evaluation of pinned AHV10."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

from ahv10_acceptance import Bar, require
from ahv10_capital_drawdown import NATIVE_SHA256, compare_terminal_drawdown
from ahv10_drawdown import compare_intrabar_drawdown, compare_native_drawdown_prefix
from ahv10_native_extension import ledger_digest, load_extension
from ahv10_native_state import bind_chunks, load_chunk, write_private


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for label in ("fixtures", "extension", "extended", "native", "private-output"):
        parser.add_argument(f"--{label}", type=Path, required=True)
    parser.add_argument("--fresh-receipt", type=Path, help="diagnose only on native main-chart candles")
    args = parser.parse_args()
    raw = args.native.read_bytes()
    require(sha256(raw).hexdigest() == NATIVE_SHA256, "native state capture hash changed")
    gold = load_extension(args.fixtures, args.extension, gold=True)[0]
    native = bind_chunks([load_chunk(raw)], ((r.start, r.end) for r in gold))
    bars = tuple(Bar(r.start, r.end, r.open, r.high, r.low, r.close, r.volume) for r in gold)
    receipt = json.loads(args.extended.read_bytes())
    scope = "locked_gold_hourly"
    if args.fresh_receipt is not None:
        fresh = json.loads(args.fresh_receipt.read_bytes())
        require(fresh.get("fresh_ohlcv_diagnostic") is True and
                fresh.get("archived_fixtures_modified") is False and
                all(r.feed is not None for r in native),
                "fresh comparison requires native candles and explicit fresh diagnostic ledger")
        fresh["strategy_tester_summary"] = receipt["strategy_tester_summary"]
        receipt = fresh
        bars = tuple(Bar(r.open_ms, r.close_ms, *r.feed) for r in native)
        scope = "native_fresh_gold_hourly_diagnostic_only"
    reconstructed = compare_intrabar_drawdown(bars, receipt, include_prefix=True)
    summary = compare_native_drawdown_prefix(native, bars, reconstructed)
    terminal = compare_terminal_drawdown(native, reconstructed)
    evidence = {
        "main_feed_scope": scope,
        "native_sha256": NATIVE_SHA256,
        "runtime_sha256": receipt.get("runtime_sha256"),
        "ledgers_sha256": {name: ledger_digest(receipt[name]) for name in ("closes", "fills", "margin")},
        "summary": summary,
        "terminal": terminal,
        "rows": [
            {"time": r.open_ms, "time_close": r.close_ms,
             "native_cumulative_max": r.values["native_max_drawdown"],
             "ohlc_reconstruction_cumulative_max": value}
            for r, value in zip(native, reconstructed["ohlc_prefix_max_drawdown"])
        ],
    }
    write_private(args.private_output, (json.dumps(evidence, default=str, sort_keys=True) + "\n").encode(),
                  args.fixtures, args.extension, args.native.parent)
    print(json.dumps({"scope": scope, "checked": summary["checked"], "matches": summary["matches"],
                      "differences": summary["differences"], "native_tick_path_observed": False}))
    if summary["differences"] or not terminal["native_terminal_within_tolerance"]:
        raise SystemExit("cumulative drawdown parity did not pass; inspect the private receipt")


if __name__ == "__main__":
    main()
