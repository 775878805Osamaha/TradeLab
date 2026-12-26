"""AHV10 extended receipt: capital-held identity and terminal-only drawdown."""
from __future__ import annotations

import argparse
from decimal import Decimal
from hashlib import sha256
import json
from pathlib import Path

from ahv10_acceptance import Bar, require
from ahv10_drawdown import compare_intrabar_drawdown, dh
from ahv10_native_extension import ledger_digest, load_extension
from ahv10_native_state import TOLERANCE, bind_chunks, load_chunk, write_private
from ahv10_state_receipt import LEDGERS, compare

# Read-only native acquisition already scoped to the documented Stage 13
# 100% long/short margin, USD denomination, unit point value, no pyramiding.
NATIVE_SHA256 = "7d069d75dfbedc0268d7be197bf92898ecb2f00bc2070b6f2f106237dc9f0fb6"


def position_capital(evaluation):
    """Not live mark-to-market margin: open cost basis × full collateral."""
    quantity = dh(evaluation["position_size"])
    count = dh(evaluation["open_trades"])
    if quantity == 0:
        require(count == 0 and evaluation["position_avg_price"] is None,
                "nonflat state fields in zero-size position")
        return Decimal(0)
    require(count == 1 and evaluation["position_avg_price"] is not None,
            "capital-held identity needs exactly one observed open trade")
    average = dh(evaluation["position_avg_price"])
    require(average > 0, "nonpositive entry price")
    return abs(quantity) * average


def compare_capital(native, local):
    require(len(native) == len(local) and native, "empty or incomplete capital scope")
    report = {
        name: {"matches": 0, "differences": 0, "maximum_absolute_difference": Decimal(0),
               "first_difference": None}
        for name in ("native_identity", "locked_local_to_native")
    }
    for n, l in zip(native, local):
        require((n.open_ms,n.close_ms) == (l["time"],l["time_close"]),
                "capital comparison candle alignment differs")
        held = dh(n.values["capital_held"])
        require(held >= 0, "negative native capital held")
        for name, row in (("native_identity",n.values),("locked_local_to_native",l["evaluation"])):
            derived = position_capital(row)
            gap = abs(derived - held)
            value = report[name]
            value["maximum_absolute_difference"] = max(value["maximum_absolute_difference"],gap)
            if gap <= TOLERANCE:
                value["matches"] += 1
            else:
                value["differences"] += 1
                if value["first_difference"] is None:
                    value["first_difference"] = {
                        "index": n.index, "open_ms": n.open_ms, "derived": derived,
                        "native": held, "difference": derived - held
                    }
    return report


def compare_terminal_drawdown(native, reconstruction):
    require(native and native[0].index == 0, "terminal metric needs full native history")
    values = tuple(dh(row.values["native_max_drawdown"]) for row in native)
    require(all(row.index == i for i,row in enumerate(native)) and values[0] == 0 and
            all(a <= b + TOLERANCE for a,b in zip(values,values[1:])),
            "invalid native maximum-drawdown history")
    require(reconstruction["native_tick_path_observed"] is False,
            "unapproved reconstruction scope")
    local = dh(reconstruction["local"])
    workbook = dh(reconstruction["native_workbook"])
    final = values[-1]
    require(min(local,workbook,final) >= 0, "negative terminal drawdown")
    return {
        "native_terminal_exact": final,
        "reconstructed_terminal": local,
        "workbook_display": workbook,
        "native_terminal_difference": local - final,
        "native_terminal_within_tolerance": abs(local - final) <= TOLERANCE,
        "workbook_within_display_tolerance": abs(local - workbook) <= Decimal(".005"),
        "native_prefix_monotonicity_checks": len(values) - 1,
        "per_bar_drawdown_parity_verified": False,
        "native_intrabar_equity_path_observed": False,
    }


def run(observer, extended, native_raw, gold):
    require(sha256(native_raw).hexdigest() == NATIVE_SHA256, "native raw capture hash changed")
    chunk = load_chunk(native_raw)
    aligned = compare(observer, extended, [chunk], gold_feed=gold)
    native = bind_chunks([chunk], ((b.start,b.end) for b in gold))
    bars = tuple(Bar(b.start,b.end,b.open,b.high,b.low,b.close,b.volume) for b in gold)
    reconstruction = compare_intrabar_drawdown(bars, extended)
    capital = compare_capital(native, observer["rows"])
    terminal = compare_terminal_drawdown(native, reconstruction)
    return {
        "format": "AHV10_CAPITAL_AND_TERMINAL_DRAWDOWN_V1",
        "profile": "AHV10 historical confirmed evaluation, full USD collateral, unit point value",
        "bars": aligned["compared_bars"],
        "archive_native_feed_mismatch_bars": aligned["native_chart_ohlcv"]["differing_bars"],
        "state_grade_blocked_by_chart_feed": aligned["state_grade_blocked_by_chart_feed"],
        "full_state_parity_verified": False,
        "native_raw_sha256": NATIVE_SHA256,
        "runtime_sha256": observer["runtime_sha256"],
        "observer_rows_sha256": observer["rows_sha256"],
        "ledgers_sha256": {key: ledger_digest(extended[key]) for key in LEDGERS},
        "capital_held": capital,
        "terminal_drawdown": terminal,
        "scoped_checks_passed": capital["native_identity"]["differences"] == 0
                                and terminal["native_terminal_within_tolerance"]
                                and terminal["workbook_within_display_tolerance"],
    }


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for key in ("observer","extended","native","fixtures","extension","private-output"):
        p.add_argument("--" + key,type=Path,required=True)
    p.add_argument("--ledger-output",type=Path,
                   help="optional new private JSON with all verified execution and margin records")
    a = p.parse_args()
    extended = json.loads(a.extended.read_bytes())
    gold = load_extension(a.fixtures,a.extension,gold=True)[0]
    result = run(json.loads(a.observer.read_bytes()),extended,a.native.read_bytes(),gold)
    encode = lambda obj: (json.dumps(obj,default=str,sort_keys=True) + "\n").encode()
    roots = (a.fixtures,a.extension)
    write_private(a.private_output,encode(result),*roots)
    if a.ledger_output and result["scoped_checks_passed"]:
        bundle = {
            "format": "AHV10_ACCEPTED_EXTENDED_EXECUTION_LEDGER_V1",
            "runtime_sha256": result["runtime_sha256"],
            "pinned_source_sha256": extended["source_sha256"],
            "extension_sha256": extended["extension_sha256"],
            "ledgers_sha256": result["ledgers_sha256"],
            "native_pending_orders_observed": False,
            **{key: extended[key] for key in LEDGERS},
        }
        write_private(a.ledger_output,encode(bundle),*roots)
    # Numeric summary only: no individual entry/exit/position rows in stdout.
    print(json.dumps({
        "bars": result["bars"], "scoped_checks_passed": result["scoped_checks_passed"],
        "state_grade_blocked_by_chart_feed": result["state_grade_blocked_by_chart_feed"],
        "capital_matches": {key: value["matches"] for key,value in result["capital_held"].items()},
        "native_terminal_within_tolerance": result["terminal_drawdown"]["native_terminal_within_tolerance"],
    }))
    if not result["scoped_checks_passed"]:
        raise SystemExit("AHV10 scoped checks did not pass; inspect the private receipt")


if __name__ == "__main__":
    main()
