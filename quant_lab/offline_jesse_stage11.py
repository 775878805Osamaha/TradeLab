"""Deterministic native Jesse Spot research test: no gateways or external orders."""
from __future__ import annotations

from datetime import datetime, timezone
from decimal import Decimal as D
from hashlib import sha256
from importlib.metadata import version
from pathlib import Path
from time import perf_counter
import json
import os
import tempfile

from offline_engine_comparison import synthetic
from offline_vnpy_stage11 import disable_network


PIN = "3.7.4"
SOURCE_SHA256 = "8da083681b27272f069cc69bef297dd11f16f683d011729f03070affa0de7469"
ORIGIN_MS = int(datetime(2025, 1, 1, tzinfo=timezone.utc).timestamp() * 1000)
MINUTE_MS = 60_000
QUANTITY = D("2.5")
FEE = D(".001")


def candle_fixture(volume):
    """Same eight-bar long-side OHLC geometry as the common synthetic gap case.

    Jesse's research API requires one-minute timestamps. Use exact synthetic
    OHLC at the matching relative index with a synthetic minute clock, never
    interpolated or re-labelled public market data.
    """
    return [
        (ORIGIN_MS + i * MINUTE_MS, float(b.opening), float(b.close),
         float(b.high), float(b.low), float(volume))
        for i, b in enumerate(synthetic("long"))
    ]


def expected_execution(fee):
    # BTC Spot fee reduces received base on buy; sell charges quote fee.
    entry_px, exit_px = D(100), D(90)
    exit_qty = QUANTITY * (1 - fee)
    return {
        "entry_price": entry_px, "exit_price": exit_px, "quantity_report": QUANTITY,
        "entry_filled": QUANTITY, "exit_filled": exit_qty,
        "entry_ms": ORIGIN_MS + 2 * MINUTE_MS, "exit_ms": ORIGIN_MS + 4 * MINUTE_MS,
        "quote_fee": fee * (entry_px * QUANTITY + exit_px * exit_qty),
        "quote_net": exit_px * exit_qty * (1 - fee) - entry_px * QUANTITY,
    }


def assert_execution(result, expected):
    if result.keys() != expected.keys():
        raise AssertionError(f"ledger shape mismatch: {result.keys()}")
    for field in expected:
        if abs(D(str(result[field])) - D(str(expected[field]))) > D("1e-8"):
            raise AssertionError(f"{field}: actual {result[field]} != expected {expected[field]}")


def scenario(volume, fee, fast):
    import numpy as np
    from jesse.enums import exchanges
    from jesse.research.backtest import backtest
    from jesse.strategies import Strategy

    class GapProbe(Strategy):
        def should_long(self):
            return self.time == ORIGIN_MS + 2 * MINUTE_MS

        def should_short(self):
            return False

        def should_cancel_entry(self):
            return False

        def go_long(self):
            self.buy = (float(QUANTITY), self.price)

        def on_open_position(self, order):
            self.stop_loss = (self.position.qty, 95)

        def go_short(self):
            raise AssertionError("Spot diagnostic does not submit short orders")

    exchange = exchanges.BINANCE_SPOT
    cfg = dict(starting_balance=100000, fee=float(fee), type="spot", simulation_model="spot",
               annualization=365, exchange=exchange, warm_up_candles=0)
    route = {"exchange": exchange, "strategy": GapProbe, "symbol": "BTC-USDT", "timeframe": "1m"}
    bars = np.array(candle_fixture(volume), dtype=float)
    feed = {f"{exchange}-BTC-USDT": dict(exchange=exchange, symbol="BTC-USDT", candles=bars)}
    result = backtest(cfg, [route], [], feed, fast_mode=fast)
    if result["metrics"]["total"] != 1 or result["metrics"]["total_open_trades"] != 0:
        raise RuntimeError("Jesse did not finish the single spot round trip")
    trade, = result["trades"]
    buy, stop = trade["orders"]
    if (trade["type"], buy["side"], buy["type"], buy["status"], stop["side"], stop["type"],
            stop["status"], stop["submitted_via"]) != (
            "long", "buy", "MARKET", "EXECUTED", "sell", "STOP", "EXECUTED", "stop-loss"):
        raise AssertionError("unexpected Spot order lifecycle")
    if trade["opened_at"] != buy["executed_at"] or trade["closed_at"] != stop["executed_at"]:
        raise AssertionError("trade and order timestamps do not agree")
    return dict(entry_price=buy["price"], exit_price=stop["price"], quantity_report=trade["qty"],
                entry_filled=abs(buy["filled_qty"]), exit_filled=abs(stop["filled_qty"]),
                entry_ms=int(buy["executed_at"]), exit_ms=int(stop["executed_at"]),
                quote_fee=trade["fee"], quote_net=trade["PNL"])


def main():
    lock = disable_network()
    if version("jesse") != PIN:
        raise RuntimeError(f"expected unchanged Jesse package {PIN}")
    start = perf_counter()
    # Jesse treats cwd containing both strategies/ and storage/ as a project,
    # which activates application database config. Pass an actual Strategy class
    # to the native route API in an empty scratch directory, not a live project.
    cwd, old_home = Path.cwd(), os.environ.get("HOME")
    with tempfile.TemporaryDirectory(prefix="omx-jesse-") as tmp:
        os.environ["HOME"] = tmp
        os.chdir(tmp)
        try:
            ledger = []
            for volume in (D(".25"), D(100)):
                for fee in (D(0), FEE):
                    for fast in (False, True):
                        row = scenario(volume, fee, fast)
                        assert_execution(row, expected_execution(fee))
                        ledger.append(dict(volume=volume, configured_fee=fee, fast=fast, **row))
        finally:
            os.chdir(cwd)
            if old_home is None:
                os.environ.pop("HOME", None)
            else:
                os.environ["HOME"] = old_home
    digest = sha256(json.dumps(ledger, default=str, sort_keys=True).encode()).hexdigest()
    print(json.dumps(dict(version=PIN, rust_version=version("jesse-rust"),
                          wheel_sha256=SOURCE_SHA256, no_network=lock, private_holdout=False,
                          source="shared 8-bar synthetic gap OHLC; native Jesse minute timestamps",
                          case_count=len(ledger), ledger=ledger, result_sha256=digest,
                          host_seconds_including_imports=perf_counter() - start),
                     indent=2, sort_keys=True, default=str))


if __name__ == "__main__":
    main()
