"""No archives or Android hardware: exercise the actual worker protocol and broker."""
from contextlib import contextmanager
from copy import deepcopy
from decimal import Decimal
from dataclasses import fields, is_dataclass
import json
from hashlib import sha256
from tempfile import TemporaryDirectory
from types import SimpleNamespace
from pathlib import Path
import unittest
from unittest.mock import patch

from history_engine.backtest import (BacktestCancelled, BacktestError, BacktestScope, MAX_EQUITY_SAMPLES,
                                     _HistoricalLedger, _bar, _digest, _price, bounded_history_pages, run_backtest)
from pine_runtime import PineRuntime
from pine_strategy import Fill
from history_engine.preview import PreviewHistory
from runtime_probe.contract import MAX_ROWS, to_wire
from runtime_probe.android_preview_replay import PreviewReplayProtocol

FRAME = 60_000
IDENTITY = dict(provider="binance", venue="spot", symbol="BTCUSDT", timeframe_ms=FRAME)
SOURCE = """//@version=6
strategy("partition witness", process_orders_on_close=true)
if bar_index % 17 == 0
    strategy.entry("t", strategy.long)
if bar_index % 17 == 5 or barstate.islast
    strategy.close("t")
plot(ta.ema(close, 9))
"""
PIN = sha256(b"test-only approved snapshot").hexdigest()


def candles(count):
    for i in range(count):
        o = 100 + i % 37
        yield (i*FRAME, (i+1)*FRAME, str(o), str(o+2), str(o-1), str(o+1), "3")


class TestLease:
    def __init__(self, count=620, *, bad=False, final_pin=True):
        self.end_ms = count*FRAME
        self.first_open_ms = 0
        self.count = count
        self.opens = 0
        self.consumed = 0
        self.closed = False
        self.bad = bad
        self.final_pin = final_pin

    def iter_rows(self, start, end):
        try:
            for i, candle in enumerate(candles(self.count)):
                if start <= candle[0] < end:
                    self.consumed += 1
                    if self.bad and i == 260:
                        continue
                    yield candle
        finally:
            self.closed = True

    @contextmanager
    def open(self, check):
        self.opens += 1
        check()
        yield self
        check()
        if not self.final_pin:
            raise ValueError("final archive pin diverged")


OWNED_INPUT_SOURCE = '''//@version=6
strategy("Submitted input snapshot")
int qty = input.int(1, "Qty")
if bar_index == 0
    strategy.entry("L", strategy.long, qty=qty)
plot(strategy.position_size)
'''


class TestSubmittedPreviewInputs(unittest.TestCase):
    def receipt(self, *, replay, next_job_settings=None):
        lease = TestLease()
        settings = {"Qty": 2}
        progress = []

        @contextmanager
        def open_history(check):
            with lease.open(check) as active:
                if next_job_settings is not None:
                    settings.update(next_job_settings)
                yield active

        history = PreviewHistory("BTCUSDT", FRAME, lease.end_ms, PIN, open_history, "0.01")
        request = {"source": OWNED_INPUT_SOURCE, "inputs": settings}
        if replay:
            result = history.seek_strategy(request | {
                "scope": IDENTITY | {"close_ms": 130 * FRAME},
                "persist": False,
            })
        else:
            result = history.execute("deep_backtest_run", request | {
                "scope": IDENTITY | {"start_ms": 0, "end_ms": lease.end_ms},
            }, processed=progress.append)
            self.assertEqual((progress, lease.consumed), ([256, 512], 620))
        self.assertTrue(lease.closed)
        self.assertEqual(settings, next_job_settings or {"Qty": 2})
        return result

    def test_editing_next_job_preserves_the_current_job_receipt(self):
        for replay in (False, True):
            with self.subTest(replay=replay):
                originally_submitted = self.receipt(replay=replay)
                self.assertEqual(
                    self.receipt(replay=replay, next_job_settings={"Qty": 8}),
                    originally_submitted,
                )


class TestArchivePineSymbolIdentity(unittest.TestCase):
    def test_backtest_and_replay_share_exchange_qualified_symbol(self):
        for version in (5, 6):
            with self.subTest(version=version):
                lease = TestLease(count=6)
                history = PreviewHistory("BTCUSDT", FRAME, lease.end_ms, PIN, lease.open, "0.01")
                source = f"""//@version={version}
strategy("Offline exchange identity")
bool correct=syminfo.tickerid=="BINANCE:BTCUSDT" and syminfo.prefix=="BINANCE" and syminfo.ticker=="BTCUSDT"
if bar_index==0 and correct
    strategy.entry("origin",strategy.long,qty=2)
if bar_index==4
    strategy.close("origin")
plot(correct ? 1 : 0)
plot(strategy.netprofit)
"""
                script = {"source": source, "inputs": {}}
                run = history.execute("deep_backtest_run", script | {
                    "scope": IDENTITY | {"start_ms": 0, "end_ms": lease.end_ms},
                })["receipt"]
                frame = history.seek_strategy(script | {
                    "scope": IDENTITY | {"close_ms": lease.end_ms}, "persist": False,
                })["sealed_frame"]
                self.assertEqual((run["fills"], run["closed_trades"], run["final_net_profit"]), (2, 1, "8.00"))
                self.assertEqual([value for _, value in frame["tick"]["plots"]], [1, 8.0])
                self.assertEqual(run["market_sha256"], "a04e389b67f9860d2776f2b8ed23c0905231a373771f311ad4c84e33844412c6")

    def test_qualified_context_does_not_mount_an_additional_feed(self):
        lease = TestLease(count=6)
        history = PreviewHistory("BTCUSDT", FRAME, lease.end_ms, PIN, lease.open, "0.01")
        script = {"source": """//@version=6
strategy("Offline unmounted feed")
plot(request.security(ticker.standard(syminfo.tickerid),timeframe.period,close))
""", "inputs": {}}
        with self.assertRaisesRegex(ValueError, "requested feed unavailable; no fallback"):
            history.execute("deep_backtest_run", script | {
                "scope": IDENTITY | {"start_ms": 0, "end_ms": lease.end_ms},
            })
        with self.assertRaisesRegex(ValueError, "requested feed unavailable; no fallback"):
            history.seek_strategy(script | {
                "scope": IDENTITY | {"close_ms": lease.end_ms}, "persist": False,
            })


class TestPauseWithoutProgressSubscriber(unittest.TestCase):
    def test_native_wire_polls_one_owned_session_without_progress_and_cancels(self):
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows
        from runtime_probe.native_wire import handle_replay
        from runtime_probe.replay_worker import ReplayProtocol

        count = 620
        key = SeriesKey("binance", "BTCUSDT", FRAME)
        secret = bytes(range(32))  # deterministic synthetic fixture only
        with TemporaryDirectory() as directory:
            archive = Path(directory) / "signed.tlh"
            sealed = seal_rows(archive, secret=secret, series=key, rows=candles(count),
                               source_receipt_sha256=PIN)
            trusted = PreviewHistory.from_sealed(
                archive, secret=secret, series=key, manifest_sha256=sealed.manifest_sha256,
                closed_at_ms=count*FRAME, symbol_mintick="0.01")
            protocol = ReplayProtocol(history_provider=trusted)
            run = dict(version=1, generation=0, command="deep_backtest_run",
                       scope=IDENTITY | {"start_ms": 0, "end_ms": count*FRAME},
                       source=SOURCE, inputs={})
            wire = json.dumps(run).encode()
            baseline = json.loads(handle_replay(protocol, wire, None))
            self.assertTrue(baseline["ok"], baseline)
            self.assertEqual(baseline["receipt"]["processed"], count)

            signals = iter((True, False, False))
            with patch("history_engine.backtest.sleep") as waiting:
                resumed = json.loads(handle_replay(
                    protocol, wire, None, pause_requested=lambda: next(signals)))
            waiting.assert_called_once_with(0.025)
            self.assertEqual(resumed, baseline)
            self.assertIsNone(next(signals, None))

            for short in (1, 2, 256):
                with self.subTest(short=short):
                    short_wire = json.dumps(run | {
                        "scope": IDENTITY | {"start_ms": 0, "end_ms": short * FRAME},
                    }).encode()
                    expected_short = json.loads(handle_replay(protocol, short_wire, None))
                    self.assertTrue(expected_short["ok"], expected_short)
                    pending = iter((True, False)) if short > 1 else iter(())
                    progress = []
                    with patch("history_engine.backtest.sleep") as wait_short:
                        controlled_short = json.loads(handle_replay(
                            protocol, short_wire, None, progress=progress.append,
                            pause_requested=lambda: next(pending)))
                    self.assertEqual(wait_short.call_count, int(short > 1))
                    self.assertEqual(progress, [])
                    self.assertEqual(controlled_short, expected_short)
                    self.assertIsNone(next(pending, None))

            cancelled = False

            def pause_and_cancel():
                nonlocal cancelled
                cancelled = True
                return True

            stopped = json.loads(handle_replay(
                protocol, wire, lambda: cancelled, pause_requested=pause_and_cancel))
            self.assertFalse(stopped["ok"], stopped)
            self.assertNotIn("receipt", stopped)
            self.assertEqual(stopped["error"]["type"], "BacktestCancelled")
            self.assertEqual(json.loads(handle_replay(protocol, wire, None)), baseline)

            def unexpected_pause():
                self.fail("non-run history or stale requests must not poll pause")

            coverage = run | {"command": "deep_backtest_coverage", "scope": IDENTITY}
            del coverage["inputs"], coverage["source"]
            self.assertTrue(json.loads(handle_replay(
                protocol, json.dumps(coverage).encode(), None, pause_requested=unexpected_pause))["ok"])
            self.assertFalse(json.loads(handle_replay(
                protocol, json.dumps(run | {"generation": 1}).encode(), None,
                pause_requested=unexpected_pause))["ok"])


class TestDeepBacktestProtocol(unittest.TestCase):
    def protocol(self, lease=None, wall=120):
        ctx = TemporaryDirectory()
        self.addCleanup(ctx.cleanup)
        provision = None if lease is None else PreviewHistory(
            "BTCUSDT", FRAME, lease.end_ms, PIN, lease.open, "0.01", wall_budget_seconds=wall)
        worker = PreviewReplayProtocol(ctx.name, history_provider=provision)
        self.addCleanup(worker._preview_store.close)
        return worker

    def run_request(self, p, count=620, **top):
        request = dict(version=1, generation=0, command="deep_backtest_run",
                       scope=IDENTITY | {"start_ms": 0, "end_ms": count*FRAME}, source=SOURCE, inputs={}) | top
        return p.handle(request)

    def test_market_hash_matches_legacy_json_bytes_and_preserves_exact_text(self):
        rows = list(candles(522))
        rows[1] = (*rows[1][:2], "101.00000000000000001", "103.00", "100",
                   "102.0000", "-0")
        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, len(rows) * FRAME,
                              len(rows) * FRAME, MAX_ROWS)
        with patch("history_engine.backtest._digest_market_row", side_effect=_digest):
            baseline = run_backtest(SOURCE, scope, (rows,))
        candidate = run_backtest(SOURCE, scope, (rows[:256], rows[256:]))
        self.assertEqual(candidate, baseline)
        normalized = list(rows)
        normalized[1] = (*normalized[1][:-1], "0")
        self.assertNotEqual(candidate.market_sha256,
                            run_backtest(SOURCE, scope, (normalized,)).market_sha256)

    def test_strategy_receipt_hash_matches_legacy_encoder_with_real_trades(self):
        def legacy_encode(value):
            if isinstance(value, Decimal):
                return {"decimal": str(value)}
            if is_dataclass(value) and not isinstance(value, type):
                return {"type": type(value).__name__,
                        "fields": {f.name: getattr(value, f.name) for f in fields(value)}}
            raise TypeError(type(value))

        def legacy_digest(digest, value):
            digest.update(json.dumps(value, ensure_ascii=True, allow_nan=False,
                                     sort_keys=True, default=legacy_encode).encode("ascii"))
            digest.update(b"\n")

        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, 620 * FRAME, 620 * FRAME, MAX_ROWS)
        with patch("history_engine.backtest._digest", side_effect=legacy_digest):
            baseline = run_backtest(SOURCE, scope, (candles(620),))
        actual = run_backtest(SOURCE, scope, bounded_history_pages(iter(candles(620)), 256))
        self.assertGreater(actual.fills, 0)
        self.assertGreater(actual.closed_trades, 0)
        self.assertEqual(actual, baseline)

    def test_cached_decimal_parser_matches_uncached_full_receipt_and_retires(self):
        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, 620 * FRAME,
                              620 * FRAME, MAX_ROWS)
        with patch("history_engine.backtest._price", wraps=_price) as uncached:
            with patch("history_engine.backtest._backtest_price_parser", return_value=(uncached, lambda: SimpleNamespace(hits=0, misses=0))):
                expected = run_backtest(SOURCE, scope, (candles(620),))
            self.assertEqual(uncached.call_count, 3100)
        with patch("history_engine.backtest._price", wraps=_price) as parsed:
            for run in range(1, 3):
                receipt = run_backtest(SOURCE, scope,
                                       bounded_history_pages(iter(candles(620)), 256))
                self.assertEqual(receipt, expected)
                self.assertEqual(parsed.call_count, run * 41)

    def test_sparse_decimal_cache_is_bypassed_after_the_bounded_probe(self):
        rows = [(i * FRAME, (i + 1) * FRAME, str(5 * i + 2), str(5 * i + 3),
                 str(5 * i + 1), str(5 * i + 2), f"0.{10000000 + i}")
                for i in range(256)]
        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, 256 * FRAME,
                              256 * FRAME, MAX_ROWS)
        with patch("history_engine.backtest._price", wraps=_price) as parsed:
            run_backtest(SOURCE, scope, (rows,))
        self.assertEqual(parsed.call_count, 128 * 4 + 128 * 5)

    def test_sealed_progress_callback_retires_and_refuses_invalid_adapter_counts(self):
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows

        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.tlh"
            key = SeriesKey("binance", "BTCUSDT", FRAME, "spot")
            secret = b"a" * 32
            archive = seal_rows(path, secret=secret, series=key, rows=candles(620),
                                source_receipt_sha256=PIN)
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=key, manifest_sha256=archive.manifest_sha256,
                closed_at_ms=620 * FRAME, symbol_mintick="0.01",
            )
            request = dict(version=1, generation=0, command="deep_backtest_run",
                           scope=IDENTITY | {"start_ms": 0, "end_ms": 620*FRAME},
                           source=SOURCE, inputs={})
            oracle = provision.execute("deep_backtest_run", request)

            for invalid in (None, 256, 512.0, 500, 620, 768):
                with self.subTest(invalid=invalid):
                    retained, events = [], []

                    class Adapter:
                        def execute(self, cmd, req, *, processed, **kwargs):
                            retained.append(processed)
                            def report(count):
                                processed(count)
                                if invalid is not None and count == 256:
                                    processed(invalid)
                            return provision.execute(cmd, req, processed=report, **kwargs)

                    with TemporaryDirectory() as checkpoints:
                        p = PreviewReplayProtocol(checkpoints, history_provider=Adapter())
                        try:
                            result = p.handle(request, progress=events.append)
                            if invalid is None:
                                self.assertTrue(result["ok"], result)
                                self.assertEqual(result["receipt"], oracle["receipt"])
                            else:
                                self.assertFalse(result["ok"], result.keys())
                                self.assertNotIn("receipt", result)
                            expected = [256, 512] if invalid is None else [256]
                            self.assertEqual([event["processed"] for event in events], expected)
                            retained[0](768)
                            self.assertEqual([event["processed"] for event in events], expected)
                        finally:
                            p._preview_store.close()

    def test_progress_is_nondecreasing_nonterminal_and_final_pin_can_still_fail(self):
        report = []
        p = self.protocol(TestLease(final_pin=False))
        request = dict(version=1, generation=0, command="deep_backtest_run",
                       scope=IDENTITY | {"start_ms": 0, "end_ms": 620*FRAME},
                       source=SOURCE, inputs={})
        result = p.handle(request, progress=report.append)
        self.assertFalse(result["ok"])
        self.assertNotIn("receipt", result)
        self.assertEqual([event["processed"] for event in report], [256, 512])
        self.assertTrue(all(event["event"] == "backtest_progress" for event in report))
    
    def test_fails_without_mount_and_never_accepts_client_path(self):
        response = self.run_request(self.protocol())
        self.assertEqual(response["error"]["message"], "trusted Android history is not mounted")
        lease = TestLease()
        self.assertFalse(self.run_request(self.protocol(lease), path="/tmp/private.db")["ok"])
        self.assertEqual(lease.opens, 0)

    def test_coverage_returns_only_metadata_then_streams_same_state(self):
        lease = TestLease()
        p = self.protocol(lease)
        coverage = p.handle(dict(version=1, generation=0, command="deep_backtest_coverage", scope=IDENTITY))
        self.assertEqual(coverage["coverage"], IDENTITY | {"first_open_ms":0,"end_ms":620*FRAME,
                                                                           "rows":620,"max_run_bars":MAX_ROWS,
                                                                           "archive_sha256":PIN})
        self.assertEqual(lease.consumed, 0)
        expected = run_backtest(SOURCE, BacktestScope("binance","BTCUSDT",FRAME,0,620*FRAME,
                                                     620*FRAME,MAX_ROWS,"0.01"), [tuple(candles(620))], inputs={})
        got = self.run_request(p)
        self.assertTrue(got["ok"], got)
        self.assertEqual(got["receipt"]["sha256"], expected.strategy_sha256)
        self.assertEqual(got["receipt"]["market_sha256"], expected.market_sha256)
        self.assertEqual(got["receipt"]["final_equity"], to_wire(expected.final_equity))
        self.assertEqual(got["receipt"]["closed_trades"], expected.closed_trades)
        self.assertGreater(expected.closed_trades, 0)
        curve = got["receipt"]["equity_curve"]
        self.assertEqual(len(curve), MAX_EQUITY_SAMPLES)
        self.assertEqual([item["open_ms"] for item in curve],
                         [i*619//255*FRAME for i in range(MAX_EQUITY_SAMPLES)])
        self.assertEqual(curve[-1]["equity"], got["receipt"]["final_equity"])
        oracle = PineRuntime(SOURCE, audit_strategy=True)
        peak = oracle.broker.config.initial_capital
        witnessed = {}
        for index, raw in enumerate(candles(620)):
            last = index == 619
            oracle.step(_bar(raw, index * FRAME, FRAME), dataset_last=last,
                        last_confirmed_history=last)
            marked = oracle.last_strategy_receipt.post_fill.equity
            peak = max(peak, marked)
            witnessed[raw[0]] = (marked, peak - marked)
        self.assertEqual([(Decimal(point["equity"]), Decimal(point["drawdown"])) for point in curve],
                         [witnessed[point["open_ms"]] for point in curve])
        self.assertEqual(Decimal(got["receipt"]["max_drawdown"]),
                         max(loss for _, loss in witnessed.values()))
        self.assertEqual(lease.consumed, 620)
        self.assertTrue(lease.closed)

    def test_sampled_drawdown_retains_a_peak_on_an_unsampled_bar(self):
        source = """//@version=6
strategy("peak witness", initial_capital=1000, process_orders_on_close=true)
if bar_index == 0
    strategy.entry("one", strategy.long, qty=1)
"""
        rows = []
        for i in range(257):
            mark = "150" if i == 255 else "100"
            rows.append((i * FRAME, (i + 1) * FRAME, mark, mark, mark, mark, "1"))
        equity, drawdown = [], []
        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, 257 * FRAME, 257 * FRAME, MAX_ROWS, "0.01")
        receipt = run_backtest(source, scope, (rows[:200], rows[200:]),
                               collect_equity=equity, collect_drawdown=drawdown)
        self.assertEqual((len(equity), len(drawdown)), (256, 256))
        self.assertNotIn(255 * FRAME, [time for time, _ in equity])
        self.assertTrue(all(value == Decimal(1000) for _, value in equity))
        self.assertEqual(drawdown[:-1], [Decimal(0)] * 255)
        self.assertEqual(drawdown[-1], Decimal(50))
        self.assertEqual(receipt.max_drawdown, Decimal(50))

    def test_one_bar_curve_and_no_leak_of_partial_samples(self):
        p = self.protocol(TestLease(1))
        one = self.run_request(p, 1)
        self.assertTrue(one["ok"], one)
        receipt = one["receipt"]
        point, = receipt["equity_curve"]
        self.assertEqual(point["open_ms"], 0)
        self.assertEqual(point["equity"], receipt["final_equity"])
        self.assertEqual(Decimal(point["drawdown"]), Decimal(0))

        out, loss = [], []
        short = [tuple(candles(12))]
        with self.assertRaisesRegex(BacktestError, "incomplete"):
            run_backtest(SOURCE, BacktestScope("binance","BTCUSDT",FRAME,0,14*FRAME,
                                              14*FRAME,MAX_ROWS), short, collect_equity=out, collect_drawdown=loss)
        self.assertEqual((out, loss), ([], []))

    def test_compact_ledger_matches_legacy_through_multiple_blocks(self):
        n = 2600
        actual = self.run_request(self.protocol(TestLease(n)), n)
        self.assertTrue(actual["ok"], actual)
        expected = run_backtest(SOURCE, BacktestScope("binance","BTCUSDT",FRAME,0,n*FRAME,
                                                     n*FRAME,MAX_ROWS,"0.01"), (candles(n),), inputs={})
        receipt = actual["receipt"]
        self.assertGreater(expected.closed_trades, 128)
        self.assertGreater(expected.fills, 256)
        self.assertEqual(receipt["sha256"], expected.strategy_sha256)
        self.assertEqual(receipt["market_sha256"], expected.market_sha256)
        self.assertEqual(receipt["final_equity"], to_wire(expected.final_equity))
        # An independent unpaged broker run is the oracle, not the UI export.
        scope = BacktestScope("binance", "BTCUSDT", FRAME, 0, n*FRAME, n*FRAME, MAX_ROWS)
        oracle = PineRuntime(SOURCE, inputs={}, chart_symbol="BINANCE:BTCUSDT",
                             chart_timeframe="1", symbol_mintick=0.01, audit_strategy=True)
        full = []
        for i, raw in enumerate(candles(n)):
            oracle.step(_bar(raw, i*FRAME, FRAME),
                        dataset_last=i+1 == n, last_confirmed_history=i+1 == n)
            full.extend(oracle.last_strategy_receipt.post_fill.new_closed)
        expected_suffix = [
            dict(entry_bar=t.entry_bar, exit_bar=t.exit_bar, side=t.direction,
                 quantity=t.quantity, entry_price=t.entry_price,
                 exit_price=t.exit_price, net=t.net_profit)
            for t in full[-24:]
        ]
        self.assertEqual(len(full), expected.closed_trades)
        self.assertEqual(receipt["recent_closed"], to_wire(expected_suffix))

        out = []
        with self.assertRaisesRegex(BacktestError, "incomplete"):
            run_backtest(SOURCE, scope, (candles(75),), collect_closed_trades=out)
        self.assertEqual(out, [])
        same = []
        with self.assertRaisesRegex(BacktestError, "separate empty closed"):
            run_backtest(SOURCE, scope, (candles(n),),
                         collect_closed_trades=same, collect_equity=same)
        self.assertEqual(same, [])

    def test_copy_on_write_ledger_detaches_suffix_and_rejects_mutable_rows(self):
        fill = lambda i: Fill(str(i), "entry", i, i, "close", "long", Decimal(1), Decimal(10), Decimal(0))
        expected = [fill(i) for i in range(195)]
        original = _HistoricalLedger(Fill)
        original.extend(expected)
        candidate = deepcopy(original)
        self.assertIs(candidate._blocks, original._blocks)
        self.assertIs(candidate._tail, original._tail)
        for n in (194, 192, 191, 130, 128, 127, 64, 63, 0):
            with self.subTest(n=n):
                del candidate[n:]
                self.assertEqual(list(candidate), expected[:n])
                self.assertEqual(list(reversed(candidate)), expected[:n][::-1])
                self.assertEqual(candidate[-7:], expected[:n][-7:])
                self.assertEqual(list(original), expected)
        candidate.append(fill(900))
        self.assertEqual(candidate[0].order_id, "900")
        invalid = fill(1000)
        object.__setattr__(invalid, "order_id", [])
        with self.assertRaisesRegex(BacktestError, "mutable"):
            candidate.append(invalid)
        self.assertEqual(len(candidate), 1)

    def test_rejects_100001_before_opening_data_and_stale_generation(self):
        lease = TestLease(MAX_ROWS+1)
        p = self.protocol(lease)
        self.assertIn("approved job bar budget", self.run_request(p, MAX_ROWS+1)["error"]["message"])
        self.assertIn("stale", self.run_request(p, generation=1)["error"]["message"])
        self.assertEqual(lease.opens,0)

    def test_late_gap_and_final_reverification_never_publish_partial_receipt(self):
        for lease in (TestLease(bad=True), TestLease(final_pin=False)):
            result = self.run_request(self.protocol(lease))
            self.assertFalse(result["ok"])
            self.assertNotIn("receipt",result)
            self.assertGreater(lease.consumed,256)
            self.assertTrue(lease.closed)

    def test_deadline_terminates_late_with_no_result(self):
        lease = TestLease()
        with patch("history_engine.preview.monotonic", side_effect=lambda: 2 if lease.consumed >= 256 else 0):
            result = self.run_request(self.protocol(lease, wall=1))
        self.assertFalse(result["ok"])
        self.assertNotIn("receipt",result)
        self.assertEqual(result["error"]["message"], "history worker time budget exceeded")
        self.assertEqual(lease.consumed, 256)
        self.assertTrue(lease.closed)

    def test_worker_preserves_cancellation_or_deadline_if_cursor_close_fails(self):
        for deadline in (False, True):
            with self.subTest(deadline=deadline):
                lease = TestLease()

                def broken(start, end):
                    try:
                        yield from TestLease.iter_rows(lease, start, end)
                    finally:
                        raise ValueError("cleanup failure")

                lease.iter_rows = broken
                worker = self.protocol(lease, wall=1)
                request = dict(version=1, generation=0, command="deep_backtest_run",
                    scope=IDENTITY | {"start_ms": 0, "end_ms": lease.end_ms},
                    source=SOURCE, inputs={})
                with patch("history_engine.preview.monotonic",
                           side_effect=lambda: 2 if deadline and lease.consumed else 0):
                    reply = worker.handle(
                        request, cancelled=lambda: not deadline and bool(lease.consumed))
                self.assertFalse(reply["ok"])
                self.assertNotIn("receipt", reply)
                self.assertEqual(lease.consumed, 1)
                self.assertTrue(lease.closed)
                self.assertEqual(reply["error"]["type"],
                                 "BacktestDeadline" if deadline else "BacktestCancelled")

    def test_worker_retires_cursor_before_prefetch_on_first_row_cancellation(self):
        lease = TestLease()
        worker = self.protocol(lease)
        request = dict(version=1, generation=0, command="deep_backtest_run",
                       scope=IDENTITY | {"start_ms": 0, "end_ms": lease.end_ms},
                       source=SOURCE, inputs={})
        result = worker.handle(request, cancelled=lambda: lease.consumed != 0)
        self.assertFalse(result["ok"])
        self.assertNotIn("receipt", result)
        self.assertTrue(lease.closed)
        self.assertEqual(lease.consumed, 1)

    def test_authenticated_lease_cancels_before_decoding_later_block(self):
        from history_engine.schema import SeriesKey
        from history_engine.sealed import SealedHistory, seal_rows

        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.tlh"
            key = SeriesKey("binance", "BTCUSDT", FRAME, "spot")
            secret = b"a" * 32
            approved = seal_rows(path, secret=secret, series=key, rows=candles(620),
                                 source_receipt_sha256=PIN)
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=key, manifest_sha256=approved.manifest_sha256,
                closed_at_ms=620*FRAME, symbol_mintick="0.01",
            )
            real_rows = SealedHistory._rows
            cancel_requested = False
            touched = []

            def rows(archive, index, check_cancelled=None):
                nonlocal cancel_requested
                touched.append(index)
                if index == 1:
                    cancel_requested = True
                return real_rows(archive, index, check_cancelled)

            with patch.object(SealedHistory, "_rows", rows):
                command = {
                    "scope": IDENTITY | {"start_ms": 0, "end_ms": 620*FRAME},
                    "source": SOURCE, "inputs": {},
                }
                with self.assertRaisesRegex(BacktestCancelled, "cancelled"):
                    provision.execute("deep_backtest_run", command, cancelled=lambda: cancel_requested)
            self.assertEqual(touched, [0, 1])

    def test_authenticated_wire_validation_is_inside_backtest_budget(self):
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows
        from runtime_probe import replay_worker

        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.tlh"
            key = SeriesKey("binance", "BTCUSDT", FRAME, "spot")
            secret = b"a" * 32
            approved = seal_rows(path, secret=secret, series=key, rows=candles(620),
                                 source_receipt_sha256=PIN)
            provision = PreviewHistory.from_sealed(
                path, secret=secret, series=key, manifest_sha256=approved.manifest_sha256,
                closed_at_ms=620 * FRAME, symbol_mintick="0.01", wall_budget_seconds=10,
            )
            p = PreviewReplayProtocol(folder, history_provider=provision)
            self.addCleanup(p._preview_store.close)
            request = dict(version=1, generation=0, command="deep_backtest_run",
                           scope=IDENTITY | {"start_ms": 0, "end_ms": 620 * FRAME},
                           source=SOURCE, inputs={})
            expected = p.handle(request)
            self.assertTrue(expected["ok"], expected)
            real_encode = replay_worker.encode

            for mode in ("cancel", "deadline", "success"):
                with self.subTest(mode=mode):
                    events, encoded = [], []

                    def encode(result):
                        data = real_encode(result)
                        if "receipt" in result:
                            encoded.append(result["receipt"]["processed"])
                        return data

                    with patch.object(replay_worker, "encode", encode), \
                         patch("history_engine.preview.monotonic",
                               side_effect=lambda: 11 if encoded and mode == "deadline" else 0):
                        result = p.handle(
                            request, progress=events.append,
                            cancelled=lambda: bool(encoded) and mode == "cancel",
                        )
                    self.assertEqual(encoded, [620])
                    self.assertEqual([event["processed"] for event in events], [256, 512])
                    if mode == "success":
                        self.assertEqual(result, expected)
                    else:
                        self.assertFalse(result["ok"], result.keys())
                        self.assertNotIn("receipt", result)
                        self.assertIn("cancelled" if mode == "cancel" else "time budget",
                                      result["error"]["message"])

    def test_real_sealed_provider_and_tampered_partition_fail_closed(self):
        from history_engine.schema import SeriesKey
        from history_engine.sealed import seal_rows
        with TemporaryDirectory() as folder:
            path = Path(folder) / "history.tlh"
            key = SeriesKey("binance", "BTCUSDT", FRAME, "spot")
            secret = b"a" * 32
            approved = seal_rows(path, secret=secret, series=key, rows=candles(620),
                                 source_receipt_sha256=PIN)
            provision = PreviewHistory.from_sealed(path, secret=secret, series=key,
                manifest_sha256=approved.manifest_sha256, closed_at_ms=620*FRAME, symbol_mintick="0.01")
            ctx = TemporaryDirectory()
            self.addCleanup(ctx.cleanup)
            p = PreviewReplayProtocol(ctx.name, history_provider=provision)
            self.addCleanup(p._preview_store.close)
            result = self.run_request(p)
            self.assertTrue(result["ok"], result)
            self.assertEqual(result["receipt"]["archive_sha256"], approved.manifest_sha256)
            self.assertEqual(result["receipt"]["processed"], 620)
            with path.open("r+b") as f:
                initial = f.read(1)
                f.seek(0)
                f.write(bytes([initial[0]^1]))
            bad = self.run_request(p)
            self.assertFalse(bad["ok"])
            self.assertNotIn("receipt", bad)
