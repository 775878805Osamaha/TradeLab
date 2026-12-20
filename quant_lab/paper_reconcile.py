"""Optional offline DuckDB review of paper fills. No broker write access."""
from decimal import Decimal, localcontext
from math import isclose, isfinite
from pathlib import Path
from tempfile import TemporaryDirectory
import os


def _review_events(events):
    """Check position identity, quantity conservation and realized PnL in ledger order."""
    active = None
    seen = set()
    quantity = Decimal(0)
    unit = Decimal(0)
    for expected, (seq, kind, data) in enumerate(events, 1):
        if type(seq) is not int or expected != seq:
            raise ValueError("journal gap or reordering")
        if kind == "paper_open_decision":
            fill = data["decision"]
            if fill["status"] == "rejected":
                continue
            if fill["status"] != "filled" or active or fill["order_id"] in seen:
                raise ValueError("duplicate or overlapping entry")
            active = fill["order_id"], fill["symbol"]
            seen.add(active[0])
            quantity = Decimal(fill["qty"])
            if not quantity.is_finite() or quantity <= 0:
                raise ValueError("invalid opening quantity")
            unit = Decimal(fill["basis"]) / quantity
            yield seq, kind, data, None
        elif kind in ("paper_partial_fill", "paper_close_fill"):
            if active != (data["order_id"], data["symbol"]):
                raise ValueError("unmatched exit")
            # Before partial exits, close receipts omitted qty and remaining.
            if kind == "paper_close_fill" and "qty" not in data and "remaining" not in data:
                data = dict(data, qty=str(quantity), remaining="0")
            qty = Decimal(data["qty"])
            if not qty.is_finite() or not 0 < qty <= quantity:
                raise ValueError("invalid exit quantity")
            quantity -= qty
            if quantity != Decimal(data["remaining"]) or (
                    (kind == "paper_close_fill") != (quantity == 0)):
                raise ValueError("invalid remainder")
            if not quantity:
                active = None
            yield seq, kind, data, Decimal(data["proceeds"]) - qty * unit
        elif kind not in ("halt", "paper_management", "paper_stop_update"):
            raise ValueError("unknown ledger event")


def reconcile(snapshot, destination=None):
    import duckdb
    policy = snapshot["policy"]
    if policy["mode"] != "paper-only":
        raise ValueError("paper ledger required")
    rows = []
    pnl = {}
    with localcontext() as ctx:
        ctx.prec = 60
        events = list(_review_events(snapshot["events"]))
    for seq, kind, data, expected_pnl in events:
        if kind == "paper_open_decision":
            fill = data["decision"]
            if fill["status"] != "filled":
                continue
            side, quote, price, flow = 1, data["fill_quote"]["ask"], fill["entry"], fill["basis"]
        elif kind in ("paper_partial_fill", "paper_close_fill"):
            fill = data
            pnl[seq] = Decimal(fill["pnl"]), expected_pnl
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
            if first is None and r["seq"] in pnl:
                actual, expected = pnl[r["seq"]]
                if actual != expected:
                    first = dict(seq=r["seq"], field="pnl", actual=str(actual), expected=str(expected))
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
