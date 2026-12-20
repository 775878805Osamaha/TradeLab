"""Optional offline DuckDB review of paper fills. No broker write access."""
from math import isclose, isfinite
from pathlib import Path
from tempfile import TemporaryDirectory
import os


def reconcile(snapshot, destination=None):
    import duckdb
    policy = snapshot["policy"]
    if policy["mode"] != "paper-only":
        raise ValueError("paper ledger required")
    rows = []
    for seq, kind, data in snapshot["events"]:
        if kind == "paper_open_decision":
            fill = data["decision"]
            if fill["status"] != "filled":
                continue
            side, quote, price, flow = 1, data["fill_quote"]["ask"], fill["entry"], fill["basis"]
        elif kind in ("paper_partial_fill", "paper_close_fill"):
            fill = data
            side, quote, price, flow = -1, fill["bid"], fill["exit"], fill["proceeds"]
        else:
            continue
        values = tuple(map(float, (quote, fill["qty"], price, fill["fee"], flow)))
        if not all(isfinite(x) for x in values) or min(values[:3]) <= 0:
            raise ValueError("invalid fill")
        rows.append((seq, fill["order_id"], side, *values))
    with duckdb.connect(":memory:", config={"autoinstall_known_extensions": "false",
                                            "autoload_known_extensions": "false"}) as db:
        db.execute("""CREATE TABLE fills(seq BIGINT PRIMARY KEY, oid VARCHAR, side INTEGER,
                    quoted DOUBLE, qty DOUBLE, actual DOUBLE, fee DOUBLE, flow DOUBLE)""")
        if rows:
            db.executemany("INSERT INTO fills VALUES (?,?,?,?,?,?,?,?)", rows)
        db.execute("""CREATE TEMP TABLE review AS
            WITH prices AS (SELECT *, quoted*(1+side*?) AS expected FROM fills),
            charges AS (SELECT *, expected*qty*? AS expected_fee FROM prices),
            totals AS (SELECT *, expected*qty+side*expected_fee AS expected_flow FROM charges)
            SELECT *, ? - sum(side*expected_flow) OVER (ORDER BY seq) AS cash,
                   sum(side*qty) OVER (ORDER BY seq) AS held
            FROM totals ORDER BY seq""", [float(policy["slip_bps"])/10000,
            float(policy["fee_bps"])/10000, float(policy["initial_cash"])])
        result = db.execute("SELECT * FROM review ORDER BY seq")
        names = [col[0] for col in result.description]
        records = result.fetchall()
        cash, held = float(policy["initial_cash"]), 0.
        first = None

        def check(seq, field, actual, expected):
            nonlocal first
            if first is None and not isclose(actual, expected, rel_tol=1e-12, abs_tol=1e-10):
                first = dict(seq=seq, field=field, actual=actual, expected=expected)

        for record in records:
            r = dict(zip(names, record))
            for key, reference in (("actual","expected"), ("fee","expected_fee"),
                                   ("flow","expected_flow")):
                check(r["seq"], key, r[key], r[reference])
            cash, held = r["cash"], r["held"]
        check(None, "cash", float(snapshot["cash"]), cash)
        check(None, "qty", float(snapshot["qty"]), held)
        if destination is not None:
            path = Path(destination)
            with TemporaryDirectory(dir=path.parent) as tmp:
                source = str(Path(tmp) / "review.parquet")
                db.execute("COPY review TO ? (FORMAT PARQUET)", [source])
                restored = db.execute("SELECT * FROM read_parquet(?) ORDER BY seq", [source])
                if restored.fetchall() != records:
                    raise ValueError("Parquet round trip mismatch")
                os.link(source, path)
        return dict(fills=len(rows), first_difference=first, cash=cash, qty=held)
