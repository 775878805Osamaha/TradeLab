"""Read-only Risk Officer evidence for an existing Pine development receipt."""
import argparse
import json
from pathlib import Path

from intent_backtest import read_report
from lab import POLICY
from pipeline import canonical
from runtime_probe.contract import MAX_ROWS


def _expected(lab, identifier):
    prior = read_report(lab, identifier)
    if prior is None:
        raise ValueError("existing development evidence required")
    receipt = json.loads(prior["body"])
    status = receipt.get("status")
    result = receipt.get("backtest")
    reasons = ["development_only_no_independent_validation"]
    trades = None
    if status == "BACKTESTED" and receipt.get("executed") is True and type(result) is dict:
        bars, trades, fills = (result.get(k) for k in ("bars", "closed_trades", "fills"))
        if (any(type(n) is not int for n in (bars, trades, fills))
                or not 1 <= bars <= MAX_ROWS or not 0 <= trades <= fills):
            raise ValueError("invalid backtest counts")
        if trades < POLICY.min_trades:
            reasons.append("insufficient_trades")
    elif status in ("COMPILE_REJECTED", "BACKTEST_REJECTED") and result is None:
        reasons.append("no_completed_backtest")
    else:
        raise ValueError("invalid backtest disposition")
    return canonical({
        "schema": "tradelab.quant.intent-risk-review.v1",
        "experiment_sha256": identifier,
        "backtest_receipt_sha256": prior["sha256"],
        "backtest_status": status, "closed_trades": trades,
        "minimum_trades": POLICY.min_trades,
        "reason_codes": reasons,
        # These require metrics that the compact receipt does not contain.
        # In particular its drawdown is in quote units, not a fraction.
        "not_assessed": ["return_fraction", "drawdown_fraction", "profit_factor",
                         "monthly_trade_count", "execution_risk_limits"],
        "risk_approval": False, "paper_eligible": False,
    })


def review(lab, identifier, *, persist=False):
    body = _expected(lab, identifier)
    raw = body.encode("utf-8")
    with lab.queue._transaction() as db:
        if persist:
            db.execute("CREATE TABLE IF NOT EXISTS intent_risk_review_v1 "
                       "(intent TEXT PRIMARY KEY NOT NULL, digest TEXT NOT NULL)")
        elif not db.execute("SELECT 1 FROM sqlite_master WHERE type='table' "
                            "AND name='intent_risk_review_v1'").fetchone():
            return None
        row = db.execute("SELECT digest FROM intent_risk_review_v1 WHERE intent=?",
                         (identifier,)).fetchone()
        if row is None:
            if not persist:
                return None
            digest = lab.put(raw)
            db.execute("INSERT INTO intent_risk_review_v1 VALUES (?,?)", (identifier, digest))
        else:
            digest = row[0]
            if lab.get(digest, max_bytes=4096) != raw:
                raise ValueError("risk review does not match linked evidence")
    return {"body": body, "sha256": digest}


def main():
    from local_worker import LocalLab

    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--root", required=True, type=Path)
    cli.add_argument("action", choices=("review", "read"))
    cli.add_argument("experiment_sha256")
    args = cli.parse_args()
    try:
        report = review(LocalLab(args.root), args.experiment_sha256,
                        persist=args.action == "review")
    except (ValueError, OSError):
        cli.error("linked local development evidence rejected")
    print(canonical(report))


if __name__ == "__main__":
    main()
