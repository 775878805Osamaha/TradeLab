"""Dependency-free paper ledger. Not a public/agent service or a broker adapter.

Only an owner-controlled process may supply immutable approvals and feed
quotes. SQLite filesystem access is part of that trust boundary; this module
does not offer remote authentication. All prices/cash are denominated in USDT.
"""
from contextlib import contextmanager
from dataclasses import asdict, dataclass
from datetime import datetime, timedelta, timezone
from decimal import Context, Decimal, InvalidOperation, ROUND_CEILING, ROUND_FLOOR, localcontext
import json
import re
import sqlite3


D = Decimal
RISK_DEFAULT = D("0.01")
RISK_CAP = D("0.02")
DAILY_LOSS = D("0.04")
_SYMBOL = re.compile(r"[A-Z0-9]{2,12}USDT\Z")
_HASH = re.compile(r"[0-9a-f]{64}\Z")
_ID = re.compile(r"[A-Za-z0-9_.:-]{1,128}\Z")
_PRECISION = Context(prec=60)


class PaperError(ValueError):
    """Invalid input, conflicting idempotency key or configuration."""


def _valid(value, pattern):
    return isinstance(value, str) and pattern.fullmatch(value) is not None


def _decimal(value, *, zero=False):
    if isinstance(value, bool) or not isinstance(value, (str, Decimal, int)):
        raise PaperError("exact decimal required; floats are not accepted")
    if isinstance(value, str) and not re.fullmatch(r"[0-9]{1,13}(?:\.[0-9]{1,12})?", value):
        raise PaperError("invalid decimal text")
    number = D(value)
    if (not number.is_finite() or number < 0 or (not zero and number == 0)
            or number > D("1e12") or number.as_tuple().exponent < -12):
        raise PaperError("invalid decimal value")
    return number


def _s(n):
    encoded = format(n, "f")
    if "." in encoded:
        encoded = encoded.rstrip("0").rstrip(".")
    return "0" if not n else encoded


def _utc(t):
    if not isinstance(t, datetime) or t.tzinfo is None or t.utcoffset() is None:
        raise PaperError("timestamp must include a UTC offset")
    return t.astimezone(timezone.utc)


def _json(obj):
    return json.dumps(obj, sort_keys=True, separators=(",", ":"), allow_nan=False)


@dataclass(frozen=True)
class Approval:
    strategy_id: str
    revision_sha256: str
    symbol: str
    quantity_step: str
    tick_size: str
    expires_at: datetime | None = None


@dataclass(frozen=True)
class Quote:
    symbol: str
    bid: str
    ask: str
    observed_at: datetime
    visible_ask_qty: str | None = None
    depth_sequence: int | None = None


@dataclass(frozen=True)
class OpenRequest:
    request_id: str
    strategy_id: str
    revision_sha256: str
    symbol: str
    stop: str
    target: str


class PaperBroker:
    """Single-position USDT spot simulation, market advances only.

    Entry is priced at ask plus modeled slippage and exit at bid minus modeled
    slippage. Exit triggers are observed quotes, not promised stop/limit fills.
    A halt blocks entry, not protective exits. There is no automated rearm.
    Fees/slippage and time freshness are immutable for the ledger.
    """
    MODE = "paper-only"
    MAX_QUOTE_AGE = timedelta(seconds=30)

    def __init__(self, db_path, *, initial_cash, approved=(),
                 risk_fraction=RISK_DEFAULT, fee_bps="10", slip_bps="5",
                 clock=None):
        initial = _decimal(initial_cash)
        risk = _decimal(risk_fraction)
        fee, slip = _decimal(fee_bps, zero=True), _decimal(slip_bps, zero=True)
        if not risk <= RISK_CAP or fee > 100 or slip > 100:
            raise PaperError("policy outside simulation limits")
        self._db_path = str(db_path)
        if self._db_path in (":memory:", ""):
            raise PaperError("durable SQLite path required")
        self._clock = clock or (lambda: datetime.now(timezone.utc))
        approvals = {}
        self._expiry = {}
        for row in approved:
            if (not isinstance(row, Approval)
                    or not _valid(row.strategy_id, _ID)
                    or not _valid(row.revision_sha256, _HASH)
                    or not _valid(row.symbol, _SYMBOL)):
                raise PaperError("invalid owner approval")
            key = (row.strategy_id, row.revision_sha256, row.symbol)
            if key in approvals:
                raise PaperError("duplicate approval")
            if row.expires_at is not None:
                self._expiry[key] = _utc(row.expires_at)
            approvals[key] = (_decimal(row.quantity_step), _decimal(row.tick_size))
        config = _json({
            **({"expiry": [[*k, v.isoformat()] for k, v in sorted(self._expiry.items())]}
               if self._expiry else {}),
            "version": 1, "mode": self.MODE, "initial_cash": _s(initial),
            "risk": _s(risk), "fee_bps": _s(fee), "slip_bps": _s(slip),
            "max_age_seconds": 30, "daily_loss": _s(DAILY_LOSS),
            "approvals": [[*k, *map(_s, v)] for k, v in sorted(approvals.items())],
        })
        self._config = config
        self._risk, self._fee, self._slip = risk, fee / 10000, slip / 10000
        self._approvals = approvals
        with self._transaction(verify=False) as db:
            for ddl in (
                """CREATE TABLE IF NOT EXISTS wallet (
                    singleton INTEGER PRIMARY KEY CHECK(singleton=1),
                    config TEXT NOT NULL, cash TEXT NOT NULL, equity TEXT NOT NULL,
                    day TEXT, day_equity TEXT NOT NULL, halted TEXT,
                    position TEXT)""",
                """CREATE TABLE IF NOT EXISTS requests (
                    id TEXT PRIMARY KEY, payload TEXT NOT NULL, result TEXT NOT NULL)""",
                """CREATE TABLE IF NOT EXISTS quotes (
                    symbol TEXT PRIMARY KEY, stamp TEXT NOT NULL,
                    bid TEXT NOT NULL, ask TEXT NOT NULL)""",
                """CREATE TABLE IF NOT EXISTS consumed_asks (
                    symbol TEXT PRIMARY KEY, sequence INTEGER NOT NULL)""",
                """CREATE TABLE IF NOT EXISTS audit (
                    seq INTEGER PRIMARY KEY, at TEXT NOT NULL,
                    type TEXT NOT NULL, payload TEXT NOT NULL)""",
            ):
                db.execute(ddl)
            db.execute("INSERT OR IGNORE INTO wallet VALUES (1,?,?,?,NULL,?,NULL,NULL)",
                       (config, _s(initial), _s(initial), _s(initial)))
            self._check_config(db)

    def _check_config(self, db):
        if db.execute("SELECT config FROM wallet WHERE singleton=1").fetchone()[0] != self._config:
            raise PaperError("owner policy or approvals differ from persisted configuration")

    @contextmanager
    def _transaction(self, *, verify=True):
        db = sqlite3.connect(self._db_path, timeout=5, isolation_level=None)
        db.row_factory = sqlite3.Row
        try:
            db.execute("PRAGMA synchronous=FULL")
            db.execute("BEGIN IMMEDIATE")
            if verify:
                self._check_config(db)
            with localcontext(_PRECISION):
                yield db
            db.commit()
        except BaseException:
            db.rollback()
            raise
        finally:
            db.close()

    def _event(self, db, now, kind, payload):
        db.execute("INSERT INTO audit (at,type,payload) VALUES (?,?,?)",
                   (now.isoformat(), kind, _json(payload)))

    @staticmethod
    def _wallet(db):
        return db.execute("SELECT * FROM wallet WHERE singleton=1").fetchone()

    def _halt(self, db, now, reason):
        previous = self._wallet(db)["halted"]
        if previous is None:
            db.execute("UPDATE wallet SET halted=? WHERE singleton=1", (reason,))
            self._event(db, now, "halt", {"reason": reason})

    def emergency_halt(self):
        """Owner/service only. Deliberately cannot be cleared by this module."""
        with self._transaction() as db:
            self._halt(db, _utc(self._clock()), "emergency")

    def _quote(self, db, quote, now, tick):
        if not isinstance(quote, Quote) or not _valid(quote.symbol, _SYMBOL):
            raise PaperError("expected Binance spot symbol and quote")
        stamp = _utc(quote.observed_at)
        if stamp > now or now - stamp > self.MAX_QUOTE_AGE:
            raise PaperError("stale_or_future_quote")
        bid, ask = _decimal(quote.bid), _decimal(quote.ask)
        if ask < bid:
            raise PaperError("crossed_quote")
        if bid % tick or ask % tick:
            raise PaperError("invalid_tick_increment")
        previous = db.execute("SELECT * FROM quotes WHERE symbol=?", (quote.symbol,)).fetchone()
        stamp_s = stamp.isoformat()
        if previous:
            if stamp < _utc(datetime.fromisoformat(previous["stamp"])):
                raise PaperError("out_of_order_quote")
            if (stamp_s == previous["stamp"]
                    and (bid != D(previous["bid"]) or ask != D(previous["ask"]))):
                raise PaperError("conflicting_quote")
        db.execute("INSERT OR REPLACE INTO quotes VALUES (?,?,?,?)",
                   (quote.symbol, stamp_s, _s(bid), _s(ask)))
        return bid, ask

    def _equities(self, db, now, bid=None):
        wallet = self._wallet(db)
        try:
            cash, old, base = map(D, (wallet["cash"], wallet["equity"], wallet["day_equity"]))
        except (InvalidOperation, TypeError):
            self._halt(db, now, "invalid_equity")
            return None
        if (not all(n.is_finite() for n in (cash, old, base))
                or cash < 0 or old <= 0 or base <= 0):
            self._halt(db, now, "invalid_equity")
            return None
        day = now.date().isoformat()
        if wallet["day"] and wallet["day"] > day:
            self._halt(db, now, "clock_regression")
            return None
        if wallet["day"] != day:
            base = old
        position = json.loads(wallet["position"]) if wallet["position"] else None
        if position and bid is None:
            return None
        equity = cash
        if position:
            equity += D(position["qty"]) * bid * (1 - self._slip) * (1 - self._fee)
        if equity <= 0:
            self._halt(db, now, "invalid_equity")
            return None
        db.execute("UPDATE wallet SET equity=?,day=?,day_equity=? WHERE singleton=1",
                   (_s(equity), day, _s(base)))
        if equity <= base * (1 - DAILY_LOSS):
            self._halt(db, now, "daily_loss")
        return cash, equity

    def submit_spot_depth(self, request, gate):
        """Owner-controlled simulation only. Cap an IOC entry at observed best ask size."""
        from spot_feed import SpotDepthGate
        if not isinstance(gate, SpotDepthGate):
            raise PaperError("spot depth observer required")
        now = _utc(self._clock())
        book = gate.depth(now_ms=int(now.timestamp()*1000), levels=1)
        if book is None:
            raise PaperError("unavailable depth")
        q = book["quote"]
        stamp = datetime(1970,1,1,tzinfo=timezone.utc) + timedelta(milliseconds=q.event_at_ms)
        quote = Quote(q.symbol, _s(q.bid), _s(q.ask), stamp, _s(book["asks"][0][1]), q.sequence)
        return self.submit(request, quote)

    def submit(self, request, quote):
        """Atomic independent risk evaluation + simulated fill. No caller approval flag."""
        if not isinstance(request, OpenRequest) or not _valid(request.request_id, _ID):
            raise PaperError("OpenRequest and idempotency key required")
        if (not _valid(request.strategy_id, _ID)
                or not _valid(request.revision_sha256, _HASH)
                or not _valid(request.symbol, _SYMBOL)):
            raise PaperError("invalid strategy or symbol")
        stop, target = _decimal(request.stop), _decimal(request.target)
        payload = _json({**asdict(request), "stop": _s(stop), "target": _s(target)})
        with self._transaction() as db:
            prior = db.execute("SELECT * FROM requests WHERE id=?",
                               (request.request_id,)).fetchone()
            if prior:
                if prior["payload"] != payload:
                    raise PaperError("idempotency key already used with different order")
                return json.loads(prior["result"])
            now = _utc(self._clock())
            result = self._execute(db, now, request, quote, stop, target)
            db.execute("INSERT INTO requests VALUES (?,?,?)",
                       (request.request_id, payload, _json(result)))
            self._event(db, now, "paper_open_decision", {
                "request": json.loads(payload), "decision": result,
                "fill_quote": ({
                    "bid": _s(_decimal(quote.bid)), "ask": _s(_decimal(quote.ask)),
                    "observed_at": _utc(quote.observed_at).isoformat(),
                } if result["status"] == "filled" else None),
            })
            return result

    def _execute(self, db, now, req, quote, stop, target):
        def reject(reason):
            return {"status": "rejected", "reason": reason}

        wallet = self._wallet(db)
        if wallet["halted"]:
            return reject(wallet["halted"])
        approval = self._approvals.get((req.strategy_id, req.revision_sha256, req.symbol))
        if approval is None:
            return reject("not_owner_approved")
        deadline = self._expiry.get((req.strategy_id, req.revision_sha256, req.symbol))
        if deadline is not None and now >= deadline:
            return reject("approval_expired")
        if wallet["position"] is not None:
            return reject("position_already_open")
        if not isinstance(quote, Quote) or quote.symbol != req.symbol:
            return reject("wrong_symbol_quote")
        step, tick = approval
        if stop % tick or target % tick:
            return reject("invalid_tick_increment")
        try:
            bid, ask = self._quote(db, quote, now, tick)
        except PaperError as exc:
            return reject(str(exc))
        entry = ask * (1 + self._slip)
        if not stop < bid <= ask <= entry < target:
            return reject("wrong_stop_or_target")
        try:
            reconciled = D(wallet["equity"]) == D(wallet["cash"])
        except (InvalidOperation, TypeError):
            reconciled = False
        if not reconciled:
            self._halt(db, now, "invalid_equity")
            return reject("invalid_equity")
        values = self._equities(db, now)
        if values is None or self._wallet(db)["halted"]:
            return reject(self._wallet(db)["halted"] or "unverified_equity")
        cash, equity = values
        basis = entry * (1 + self._fee)
        stop_exit = stop * (1 - self._slip) * (1 - self._fee)
        unit_loss = basis - stop_exit
        qty = (min(cash / basis, equity * self._risk / unit_loss) / step
               ).to_integral_value(rounding=ROUND_FLOOR) * step
        cap = {}
        if quote.visible_ask_qty is not None or quote.depth_sequence is not None:
            seq = quote.depth_sequence
            if type(seq) is not int or not 0 <= seq < 2**63 or now - _utc(quote.observed_at) > timedelta(seconds=5):
                return reject("invalid_or_stale_depth")
            previous = db.execute("SELECT sequence FROM consumed_asks WHERE symbol=?",
                                  (req.symbol,)).fetchone()
            if previous and previous[0] >= seq:
                return reject("depth_already_consumed")
            visible = _decimal(quote.visible_ask_qty, zero=True)
            desired = qty
            qty = min(qty, (visible / step).to_integral_value(rounding=ROUND_FLOOR) * step)
            if qty == 0:
                return reject("no_fillable_ask")
            cap = dict(fill_model="visible_best_ask_ioc", depth_sequence=seq,
                       visible_ask_qty=_s(visible), requested_qty=_s(desired),
                       cancelled_qty=_s(desired - qty), partial=qty < desired)
        # In addition to conservative decimal floors, compare the actual
        # debit/risk products before writing either side of the ledger.
        debit, risk_at_stop = basis * qty, unit_loss * qty
        if qty <= 0 or debit > cash or risk_at_stop > equity * self._risk:
            return reject("insufficient_cash_or_risk_budget")
        if cap:
            db.execute("INSERT OR REPLACE INTO consumed_asks VALUES (?,?)",
                       (req.symbol, quote.depth_sequence))
        new_cash = cash - debit
        outcome = {**cap, "status": "filled", "order_id": req.request_id,
                   "symbol": req.symbol, "qty": _s(qty), "entry": _s(entry),
                   "fee": _s(qty * entry * self._fee),
                   "basis": _s(debit), "risk_at_stop": _s(risk_at_stop),
                   "risk_budget": _s(equity * self._risk),
                   "stop": _s(stop), "target": _s(target), "tick_size": _s(tick),
                   "quantity_step": _s(step), "revision": 0}
        db.execute("UPDATE wallet SET cash=?,position=? WHERE singleton=1",
                   (_s(new_cash), _json(outcome)))
        self._equities(db, now, bid)
        return outcome

    def manage(self, request_id, order_id, revision, quote, *, reduce_by=None,
               trail=None, break_even=False):
        """Owner-only. Bind a reduction or stop change to the observed position."""
        if (not _valid(request_id, _ID) or not _valid(order_id, _ID)
                or type(revision) is not int or revision < 0 or type(break_even) is not bool
                or (reduce_by is None and trail is None and not break_even)):
            raise PaperError("invalid management request")
        action = dict(order_id=order_id, revision=revision, break_even=break_even,
                      reduce_by=None if reduce_by is None else _s(_decimal(reduce_by)),
                      trail=None if trail is None else _s(_decimal(trail)))
        with self._transaction() as db:
            payload = _json(action)
            prior = db.execute("SELECT * FROM requests WHERE id=?", (request_id,)).fetchone()
            if prior:
                if prior["payload"] != payload:
                    raise PaperError("conflicting management request")
                return json.loads(prior["result"])
            now = _utc(self._clock())
            result = self._advance(db, now, quote, action)
            db.execute("INSERT INTO requests VALUES (?,?,?)", (request_id, payload, _json(result)))
            self._event(db, now, "paper_management", dict(request_id=request_id,
                        action=action, result=result))
            return result

    def mark(self, quote):
        with self._transaction() as db:
            return self._advance(db, _utc(self._clock()), quote, None)

    def _advance(self, db, now, quote, action):
        wallet = self._wallet(db)
        if not wallet["position"]:
            if action:
                raise PaperError("no open position")
            return None
        p = json.loads(wallet["position"])
        revision = p.get("revision", 0)
        if action and (p["order_id"] != action["order_id"] or revision != action["revision"]):
            raise PaperError("stale position")
        if not isinstance(quote, Quote) or quote.symbol != p["symbol"]:
            raise PaperError("wrong_symbol_quote")
        bid, ask = self._quote(db, quote, now, D(p["tick_size"]))
        if self._equities(db, now, bid) is None:
            return None
        reason = ("stop" if bid <= D(p["stop"]) else
                  "target" if bid >= D(p["target"]) else None)
        held = qty = D(p["qty"])
        tick = D(p["tick_size"])
        basis = D(p["basis"])
        remaining = None
        if not reason:
            previous = D(p["stop"])
            stop = previous
            if action and action["trail"]:
                distance = D(action["trail"])
                if distance % tick or distance > bid - previous:
                    raise PaperError("invalid trailing distance")
                if "trail" in p and distance > D(p["trail"]):
                    raise PaperError("cannot loosen trail")
                p["trail"] = _s(distance)
            if "trail" in p:
                stop = max(stop, bid - D(p["trail"]))
            if action and action["break_even"]:
                net = (1 - self._slip) * (1 - self._fee)
                floor = (basis / (held * net * tick)).to_integral_value(rounding=ROUND_CEILING) * tick
                if floor >= bid:
                    raise PaperError("break-even not reached")
                stop = max(stop, floor)
            if not action and stop == previous:
                return None
            p.update(stop=_s(stop), revision=revision + 1)
            risk = D(p["entry"]) * (1 + self._fee) - stop * (1 - self._slip) * (1 - self._fee)
            p["risk_at_stop"] = _s(max(D(0), risk) * held)
            if not action or not action["reduce_by"]:
                db.execute("UPDATE wallet SET position=? WHERE singleton=1", (_json(p),))
                self._event(db, now, "paper_stop_update", dict(position=p, bid=_s(bid)))
                return p if action else None
            qty = D(action["reduce_by"])
            if "quantity_step" not in p or qty > held or qty % D(p["quantity_step"]):
                raise PaperError("invalid reduction")
            reason = "manual"
            basis = qty * D(p["entry"]) * (1 + self._fee)
            if qty < held:
                left = held - qty
                p.update(qty=_s(left), basis=_s(D(p["basis"]) - basis),
                         fee=_s(left * D(p["entry"]) * self._fee),
                         risk_at_stop=_s(left * max(D(0), risk)))
                remaining = _json(p)
        fill = bid * (1 - self._slip)
        fee = fill * qty * self._fee
        proceeds = fill * qty - fee
        cash = D(wallet["cash"]) + proceeds
        result = {"order_id": p["order_id"], "symbol": p["symbol"],
                  "qty": _s(qty), "remaining": _s(held - qty),
                  "reason": reason, "exit": _s(fill), "fee": _s(fee),
                  "bid": _s(bid), "ask": _s(ask),
                  "observed_at": _utc(quote.observed_at).isoformat(),
                  "proceeds": _s(proceeds), "pnl": _s(proceeds - basis)}
        db.execute("UPDATE wallet SET cash=?,position=? WHERE singleton=1", (_s(cash), remaining))
        self._equities(db, now, bid)
        self._event(db, now, "paper_partial_fill" if remaining else "paper_close_fill", result)
        return result

    def status(self):
        with self._transaction() as db:
            w = self._wallet(db)
            return {"mode": self.MODE, "cash": w["cash"], "equity": w["equity"],
                    "day": w["day"], "day_equity": w["day_equity"], "halt": w["halted"],
                    "position": json.loads(w["position"]) if w["position"] else None}

    def reconciliation_snapshot(self):
        """Read journal and final balances under the same SQLite lock."""
        with self._transaction() as db:
            w = self._wallet(db)
            position = json.loads(w["position"]) if w["position"] else {}
            return dict(policy=json.loads(self._config), cash=w["cash"],
                        qty=position.get("qty", "0"), events=[
                            (row["seq"], row["type"], json.loads(row["payload"]))
                            for row in db.execute("SELECT * FROM audit ORDER BY seq")])

    def audit(self):
        with self._transaction() as db:
            return [{**dict(row), "payload": json.loads(row["payload"])}
                    for row in db.execute("SELECT * FROM audit ORDER BY seq")]
