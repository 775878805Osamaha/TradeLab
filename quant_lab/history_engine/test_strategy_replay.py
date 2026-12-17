import unittest
from pathlib import Path
from tempfile import TemporaryDirectory
from dataclasses import replace
from contextlib import contextmanager
from unittest.mock import patch

from history_engine import backtest, strategy_replay
from history_engine.preview import PreviewHistory
from history_engine.schema import SeriesKey
from history_engine.sealed import SealedHistory, seal_rows
from pine_replay_checkpoint_segments import ReplayCheckpointSegmentStore
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar
from runtime_probe.contract import encode, to_wire
from runtime_probe.replay_worker import ReplayProtocol

PERIOD = 60_000
N = 400
FIRST = 1_800_000_000_000
SERIES = SeriesKey("binance", "BTCUSDT", PERIOD)
SECRET = b"x" * 32
SOURCE = """//@version=6
strategy("Archive origin restoration")
var accum = 0.0
accum := accum + close
if bar_index % 40 == 0
    strategy.entry("long", strategy.long, qty=1)
if bar_index % 40 == 20
    strategy.close("long")
plot(accum, title="origin accumulation")
plot(barstate.islast ? 1 : 0, title="actual dataset end")
"""


class SealedStrategyReplayTests(unittest.TestCase):
    def setUp(self):
        self.temp = TemporaryDirectory()
        self.addCleanup(self.temp.cleanup)
        self.directory = Path(self.temp.name)
        self.checkpoints = self.directory / "checkpoints"
        self.checkpoints.mkdir(mode=0o700)
        self.rows = [
            (FIRST + n * PERIOD, FIRST + (n + 1) * PERIOD,
             str(100 + n % 17), str(101 + n % 17), str(99 + n % 17), str(100 + n % 17), "2")
            for n in range(N)
        ]
        self.history = self.archive("prices", self.rows)

    def test_sealed_iterator_rechecks_cancellation_after_reads_and_eof(self):
        from types import SimpleNamespace
        for cancel_at_eof in (False, True):
            retired = False
            closed = []
            def provider(*args):
                nonlocal retired
                try:
                    retired = not cancel_at_eof
                    yield self.rows[0]
                    retired = True
                finally:
                    closed.append(True)

            def check():
                if retired:
                    raise strategy_replay.ReplayCancelled("retired after provider read")

            bars = strategy_replay._iter_bars(SimpleNamespace(iter_rows=provider),
                         FIRST, FIRST + PERIOD, PERIOD, check)
            if cancel_at_eof:
                self.assertEqual(next(bars)[0], self.rows[0])
            with self.assertRaisesRegex(strategy_replay.ReplayCancelled, "after provider read"):
                next(bars)
            self.assertEqual(closed, [True])

    def archive(self, name, rows):
        path = self.directory / name
        coverage = seal_rows(path, secret=SECRET, series=SERIES, rows=iter(rows),
                             source_receipt_sha256="f" * 64)
        return PreviewHistory.from_sealed(path, secret=SECRET, series=SERIES,
            manifest_sha256=coverage.manifest_sha256, closed_at_ms=FIRST + N * PERIOD,
            symbol_mintick="0.01")

    def command(self, cursor, *, persist=False, source=SOURCE, generation=0):
        return {
            "version": 1, "command": "deep_replay_seek", "generation": generation,
            "scope": {"provider": "binance", "venue": "spot", "symbol": "BTCUSDT",
                      "timeframe_ms": PERIOD, "close_ms": FIRST + cursor * PERIOD},
            "source": source, "inputs": {}, "persist": persist,
        }

    def result(self, worker, cursor, **options):
        reply = worker.handle(self.command(cursor, **options))
        self.assertTrue(reply["ok"], reply)
        frame = reply["sealed_frame"]
        self.assertEqual(frame["cursor"], cursor)
        self.assertEqual(frame["close_ms"], FIRST + PERIOD * cursor)
        self.assertEqual(frame["rows"], [list(r) for r in self.rows[max(0, cursor - 128):cursor]])
        return frame

    def test_authenticated_adjacent_step_restores_exact_frames_and_denies_edges(self):
        reads = []
        history = self.history

        @contextmanager
        def tracking(check):
            with history.open_history(check) as lease:
                rows = lease.iter_rows

                def observe(start, end):
                    reads.append((start, end))
                    return rows(start, end)

                lease.iter_rows = observe
                yield lease

        def step(worker, current, direction, **changes):
            request = self.command(current)
            return worker.handle(request | {
                "command": "deep_replay_step", "direction": direction,
                "archive_sha256": history.archive_sha256,
            } | changes)

        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            self.result(ReplayProtocol(history_provider=history, checkpoint_store=store),
                        220, persist=True)
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=replace(history, open_history=tracking),
                                    checkpoint_store=store)
            oracle = ReplayProtocol(history_provider=history)
            for current, direction, target in ((220, "forward", 221), (221, "backward", 220)):
                with self.subTest(direction=direction):
                    reads.clear()
                    reply = step(worker, current, direction)
                    self.assertTrue(reply["ok"], reply)
                    got = reply["sealed_frame"]
                    self.assertEqual(got["frame_sha256"], self.result(oracle, target)["frame_sha256"])
                    self.assertEqual(got["processed"], target - 220)
                    self.assertEqual(got["checkpoint_cursor"], 220)
                    self.assertTrue(reads)
                    if direction == "backward":
                        self.assertEqual(reads.pop(0), (FIRST + target*PERIOD, FIRST + current*PERIOD))
                    self.assertTrue(all(a < b <= FIRST + target*PERIOD for a,b in reads))

            for current, direction, message in (
                (1, "backward", "no adjacent closed Replay candle"),
                (N, "forward", "no adjacent closed Replay candle"),
                (0, "forward", "sealed Replay does not cover the requested close"),
                (220, True, "invalid sealed Replay direction"),
            ):
                with self.subTest(current=current, direction=direction):
                    reads.clear()
                    denied = step(worker, current, direction)
                    self.assertFalse(denied["ok"])
                    self.assertEqual(denied["error"]["message"], message)
                    self.assertNotIn("sealed_frame", denied)
                    self.assertEqual(reads, [])

    def test_backward_step_requires_current_block_while_exact_predecessor_stays_available(self):
        path = self.directory / "prices"
        current, previous = 129, 128
        request = self.command(current) | {
            "command": "deep_replay_step", "direction": "backward",
            "archive_sha256": self.history.archive_sha256,
        }
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            frame = self.result(worker, previous, persist=True)
            healthy = worker.handle(request)["sealed_frame"]
            self.assertEqual((healthy["checkpoint_cursor"], healthy["processed"]), (previous, 0))
            self.assertEqual(healthy["frame_sha256"], frame["frame_sha256"])

            with SealedHistory(path, secret=SECRET, series=SERIES,
                               expected_manifest_sha256=self.history.archive_sha256) as mounted:
                offset = mounted._offsets[1][2]
            # Only the block containing the alleged current close is unreadable.
            with path.open("r+b") as fixture:
                fixture.seek(offset)
                byte = fixture.read(1)
                fixture.seek(offset)
                fixture.write(bytes((byte[0] ^ 1,)))
            denied = worker.handle(request)
            self.assertFalse(denied["ok"], denied.get("error"))
            self.assertNotIn("sealed_frame", denied)
            self.assertIn("history_seal_corrupt_data", denied["error"]["message"])
            exact = self.result(worker, previous)
            self.assertEqual((exact["checkpoint_cursor"], exact["processed"]), (previous, 0))
            self.assertEqual(exact["frame_sha256"], frame["frame_sha256"])

    def test_backward_current_probe_gap_cancellation_and_deadline_retire_lease(self):
        from types import SimpleNamespace

        for mode in ("gap", "cancel", "deadline"):
            with self.subTest(mode=mode):
                retired = False
                events = []
                start = FIRST + 128*PERIOD
                end = start + PERIOD

                @contextmanager
                def tracked(check):
                    def current_rows(a, b):
                        nonlocal retired
                        self.assertEqual((a,b), (start,end))
                        try:
                            if mode != "gap":
                                retired = True
                                yield self.rows[128]
                        finally:
                            events.append("cursor")

                    try:
                        yield SimpleNamespace(first_open_ms=FIRST, end_ms=FIRST+N*PERIOD,
                                              iter_rows=current_rows)
                    finally:
                        events.append("lease")

                provider = replace(self.history, open_history=tracked)
                request = self.command(129) | {
                    "command": "deep_replay_step", "direction": "backward",
                    "archive_sha256": provider.archive_sha256,
                }
                with patch.object(strategy_replay, "monotonic",
                                  side_effect=lambda: 121 if retired and mode == "deadline" else 0):
                    worker = ReplayProtocol(history_provider=provider)
                    reply = worker.handle(request, cancelled=lambda: retired and mode == "cancel")
                self.assertFalse(reply["ok"], reply)
                self.assertNotIn("sealed_frame", reply)
                self.assertIn("incomplete" if mode == "gap" else "cancelled", reply["error"]["message"])
                self.assertEqual(events, ["cursor", "lease"])

    def test_step_rejects_stale_archive_before_opening_and_cannot_cross_job_cap(self):
        opens = []

        @contextmanager
        def envelope(check):
            # Mirror the trusted mount contract; the cap must be enforced
            # before any attempt to inspect an anchor or candle.
            from types import SimpleNamespace
            from runtime_probe.contract import MAX_ROWS
            opens.append(True)
            def rows(start, end):
                self.fail("over-budget step read candle data")
            yield SimpleNamespace(first_open_ms=FIRST, end_ms=FIRST + (MAX_ROWS + 2)*PERIOD,
                                  iter_rows=rows)

        from runtime_probe.contract import MAX_ROWS
        mounted = replace(self.history, open_history=envelope,
                          closed_at_ms=FIRST + (MAX_ROWS + 2)*PERIOD)
        worker = ReplayProtocol(history_provider=mounted)
        request = self.command(MAX_ROWS) | {
            "command": "deep_replay_step", "direction": "forward",
            "archive_sha256": mounted.archive_sha256,
        }
        stale = worker.handle(request | {"archive_sha256": "b"*64})
        self.assertEqual(stale["error"]["message"], "stale sealed Replay archive")
        self.assertEqual(opens, [])
        for submitted in (request, self.command(MAX_ROWS + 1) | {
            "command": "deep_replay_step", "direction": "backward",
            "archive_sha256": mounted.archive_sha256,
        }):
            denied = worker.handle(submitted)
            self.assertEqual(denied["error"]["message"], "history exceeds the approved job bar budget")
            self.assertNotIn("sealed_frame", denied)
        self.assertEqual(opens, [True, True])

    def test_authenticated_lease_teardown_does_not_replace_primary_outcome(self):
        history = self.history
        real_rows = SealedHistory._rows
        for mode in ("cancel+failure", "cancel+suppression", "success+failure"):
            for use_replay in (True, False):
                with self.subTest(mode=mode, replay=use_replay):
                    touched = []

                    def rows(archive, index, check_cancelled=None):
                        decoded = real_rows(archive, index, check_cancelled)
                        touched.append(index)
                        return decoded

                    @contextmanager
                    def lease(check):
                        try:
                            with history.open_history(check) as mounted:
                                yield mounted
                        except ValueError:
                            if mode != "cancel+suppression":
                                raise ValueError("trusted lease teardown failed")
                        else:
                            raise ValueError("trusted lease teardown failed")

                    mount = replace(history, open_history=lease)
                    worker = ReplayProtocol(history_provider=mount)
                    request = self.command(220)
                    if not use_replay:
                        request = dict(version=1, generation=0, command="deep_backtest_run",
                                       scope={k: v for k,v in request["scope"].items() if k != "close_ms"}
                                           | {"start_ms": FIRST, "end_ms": FIRST + 220*PERIOD},
                                       source=SOURCE, inputs={})
                    with patch.object(SealedHistory, "_rows", rows):
                        result = worker.handle(request, cancelled=lambda: mode.startswith("cancel")
                                               and bool(touched))
                    self.assertFalse(result["ok"], result)
                    self.assertNotIn("receipt", result)
                    self.assertNotIn("sealed_frame", result)
                    expected = ("ReplayCancelled" if use_replay else "BacktestCancelled") \
                        if mode.startswith("cancel") else "ValueError"
                    self.assertEqual(result["error"]["type"], expected)
                    self.assertEqual(touched, [0] if mode.startswith("cancel") else [0, 1])

    def test_confirm_checkpoint_saves_only_the_exact_displayed_frame(self):
        capability_req = {
            "version": 1, "generation": 0, "command": "deep_replay_checkpoint_capability",
            "scope": {k: v for k,v in self.command(220)["scope"].items() if k != "close_ms"},
            "archive_sha256": self.history.archive_sha256,
        }
        unavailable = ReplayProtocol(history_provider=self.history).handle(capability_req)
        self.assertFalse(unavailable["ok"])
        self.assertNotIn("checkpoint_confirmation", unavailable)
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            cap = worker.handle(capability_req)
            self.assertEqual(cap["checkpoint_confirmation"],
                             capability_req["scope"] | {
                                 "archive_sha256": self.history.archive_sha256, "schema": 1})
            self.assertFalse(worker.handle(capability_req | {"archive_sha256": "b"*64})["ok"])
            original = self.result(worker, 220)
            request = self.command(220, persist=True) | {
                "command": "deep_replay_confirm_checkpoint",
                "archive_sha256": self.history.archive_sha256,
                "frame_sha256": original["frame_sha256"],
            }
            with patch.object(ReplayCheckpointSegmentStore, "put", autospec=True,
                              side_effect=ReplayCheckpointSegmentStore.put) as saves:
                for altered, error in (
                    ({"archive_sha256": "a"*64}, "stale sealed Replay archive"),
                    ({"frame_sha256": "b"*64}, "displayed sealed Replay frame changed"),
                    ({"source": SOURCE.replace("qty=1", "qty=2")}, "displayed sealed Replay frame changed"),
                    ({"persist": False}, "checkpoint confirmation requires persistence"),
                ):
                    reply = worker.handle(request | altered)
                    self.assertFalse(reply["ok"], reply)
                    self.assertEqual(reply["error"]["message"], error)
                    self.assertNotIn("sealed_frame", reply)
                    self.assertEqual(saves.call_count, 0)
                persisted = worker.handle(request)
                self.assertTrue(persisted["ok"], persisted)
                self.assertTrue(persisted["sealed_frame"]["checkpoint_saved"])
                self.assertEqual(persisted["sealed_frame"]["frame_sha256"],
                                 original["frame_sha256"])
                self.assertEqual(saves.call_count, 1)
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as reopened:
            restored = self.result(ReplayProtocol(history_provider=self.history,
                                                  checkpoint_store=reopened), 220)
            self.assertEqual(restored["processed"], 0)
            self.assertEqual(restored["frame_sha256"], original["frame_sha256"])

    def test_reopen_falls_back_only_to_older_checkpoint_with_intact_visible_prefix(self):
        earlier, latest = 100, 330
        path = self.directory / "prices"
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            earlier_frame = self.result(worker, earlier, persist=True)
            self.result(worker, latest, persist=True)
        with SealedHistory(path, secret=SECRET, series=SERIES,
                           expected_manifest_sha256=self.history.archive_sha256) as mounted:
            offsets = tuple(item[2] for item in mounted._offsets)

        def flip(offset):
            with path.open("r+b") as fixture:
                fixture.seek(offset)
                byte = fixture.read(1)
                fixture.seek(offset)
                fixture.write(bytes((byte[0] ^ 1,)))

        # The latest anchor is in block 2, but its visible frame includes
        # block 1. The earlier signed frame uses only intact block 0.
        flip(offsets[1])
        request = self.command(350) | {
            "command": "deep_replay_reopen_latest",
            "archive_sha256": self.history.archive_sha256,
        }
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            with patch.object(ReplayCheckpointSegmentStore, "put",
                              side_effect=AssertionError("reopen does not write")):
                reply = worker.handle(request)
                self.assertTrue(reply["ok"], reply)
                frame = reply["sealed_frame"]
                self.assertEqual((frame["cursor"], frame["checkpoint_cursor"], frame["processed"]),
                                 (earlier, earlier, 0))
                self.assertEqual(frame["frame_sha256"], earlier_frame["frame_sha256"])
                self.assertTrue(frame["checkpoint_saved"])
                exact = worker.handle(self.command(latest))
                self.assertFalse(exact["ok"], exact)
                self.assertNotIn("sealed_frame", exact)

                # No intact candidate remains. Never evaluate from origin,
                # return a partial frame, or claim the later frame was saved.
                flip(offsets[0])
                exhausted = worker.handle(request)
                self.assertFalse(exhausted["ok"], exhausted)
                self.assertNotIn("sealed_frame", exhausted)
                self.assertIn("checkpoint visible history unavailable", exhausted["error"]["message"])

                # A broken authenticated footer is a mount-level failure,
                # not a candidate-level fallback condition.
                flip(path.stat().st_size - 1)
                rejected = worker.handle(request)
                self.assertFalse(rejected["ok"], rejected)
                self.assertEqual(rejected["error"]["message"], "history_seal_not_authenticated")

    def test_reopen_latest_selects_exact_authenticated_checkpoint_below_ceiling(self):
        old, last = 129, 220
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            frames = {at: self.result(worker, at, persist=True) for at in (old, last)}
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            scans = []
            real_rows = SealedHistory._rows
            def rows(archive, index, check_cancelled=None):
                scans.append(index)
                return real_rows(archive, index, check_cancelled)
            def reopen(ceiling, **altered):
                return worker.handle(self.command(ceiling) | {
                    "command": "deep_replay_reopen_latest",
                    "archive_sha256": self.history.archive_sha256,
                } | altered)
            with patch.object(SealedHistory, "_rows", rows), \
                patch.object(ReplayCheckpointSegmentStore, "put",
                             side_effect=AssertionError("reopen must never write")):
                for ceiling, target in ((200, old), (300, last)):
                    scans.clear()
                    reply = reopen(ceiling)
                    self.assertTrue(reply["ok"], reply)
                    actual = reply["sealed_frame"]
                    self.assertEqual((actual["cursor"], actual["processed"]), (target, 0))
                    self.assertTrue(actual["checkpoint_saved"])
                    self.assertEqual(actual["frame_sha256"], frames[target]["frame_sha256"])
                    self.assertTrue(all(index <= (target-1)//128 for index in scans))
                for ceiling, changes in (
                    (120, {}),
                    (300, {"source": SOURCE.replace("qty=1", "qty=2")}),
                    (300, {"archive_sha256": "a"*64}),
                    (300, {"persist": True}),
                ):
                    scans.clear()
                    rejected = reopen(ceiling, **changes)
                    self.assertFalse(rejected["ok"], rejected)
                    self.assertNotIn("sealed_frame", rejected)
                    self.assertEqual(scans, [])

                real_get = store.get
                def evicted(route, cursor, **kwargs):
                    if cursor == last:
                        raise ValueError("candidate no longer available")
                    return real_get(route, cursor, **kwargs)
                with patch.object(store, "get", side_effect=evicted):
                    scans.clear()
                    fallback = reopen(300)
                self.assertTrue(fallback["ok"], fallback)
                self.assertEqual(fallback["sealed_frame"]["frame_sha256"],
                                 frames[old]["frame_sha256"])
                self.assertEqual(fallback["sealed_frame"]["processed"], 0)
                self.assertTrue(all(index <= 1 for index in scans))

    def test_real_pine_and_broker_restore_then_rewind_without_partial_warmup(self):
        oracle = PineReplaySession(
            [Bar(t, end, *map(float, fields)) for t, end, *fields in self.rows],
            [ReplayScript("archive", SOURCE, {"symbol_mintick": 0.01})],
            symbol="BINANCE:BTCUSDT", timeframe="1",
        )
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            first = self.result(ReplayProtocol(history_provider=self.history,
                                               checkpoint_store=store), 220, persist=True)
        self.assertEqual(first["processed"], 220)
        self.assertTrue(first["checkpoint_saved"])
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as fresh:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=fresh)
            decoded = []
            real_rows = SealedHistory._rows
            def block(archive, index, check_cancelled=None):
                decoded.append(index)
                return real_rows(archive, index, check_cancelled)
            with patch.object(SealedHistory, "_rows", block):
                resumed = self.result(worker, 220)
            self.assertEqual(decoded, [1, 0, 1])
            self.assertEqual(resumed["processed"], 0)
            self.assertEqual(resumed["checkpoint_cursor"], 220)
            self.assertEqual(resumed["frame_sha256"], first["frame_sha256"])
            for at, processed in [(241, 21), (175, 175), (400, 180)]:
                frame = self.result(worker, at)
                _key, tick, strategy = oracle.seek(at).scripts[0]
                self.assertEqual(frame["processed"], processed)
                self.assertEqual(frame["tick"], to_wire(tick))
                self.assertEqual(frame["strategy_step"], to_wire(strategy))
                self.assertEqual(frame["close_ms"], FIRST + PERIOD * at)
            changed = self.result(worker, 220, source=SOURCE.replace("qty=1", "qty=2"))
            self.assertIsNone(changed["checkpoint_cursor"])
            self.assertNotEqual(changed["frame_sha256"], first["frame_sha256"])

    def test_exact_disk_resume_does_not_open_empty_lease_suffix(self):
        source = self.history
        reads = []

        @contextmanager
        def exact_lease(check):
            with source.open_history(check) as lease:
                original = lease.iter_rows
                def rows(start, end):
                    reads.append((start, end))
                    if start >= end:
                        raise ValueError("closed archive page requires a nonempty window")
                    return original(start, end)
                lease.iter_rows = rows
                yield lease

        history = replace(source, open_history=exact_lease)
        span = lambda a, b: (FIRST + a * PERIOD, FIRST + b * PERIOD)
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            cold = self.result(ReplayProtocol(history_provider=history,
                                              checkpoint_store=store), 220, persist=True)
            self.assertTrue(cold["checkpoint_saved"])
        self.assertEqual(reads, [span(0, 220)])

        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as fresh:
            worker = ReplayProtocol(history_provider=history, checkpoint_store=fresh)
            reads.clear()
            exact = self.result(worker, 220)
            self.assertEqual(reads, [span(219, 220), span(92, 219)])
            self.assertEqual(exact["processed"], 0)
            self.assertEqual(exact["checkpoint_cursor"], 220)
            self.assertEqual(exact["frame_sha256"], cold["frame_sha256"])

            reads.clear()
            advanced = self.result(worker, 241)
            self.assertEqual(reads, [span(219, 220), span(220, 241), span(113, 219)])
            self.assertEqual(advanced["processed"], 21)
            cold_advanced = self.result(ReplayProtocol(history_provider=history), 241)
            self.assertEqual(advanced["frame_sha256"], cold_advanced["frame_sha256"])

    def test_checkpoint_boundary_uses_the_authenticated_anchor_candle_once(self):
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            initial = self.result(worker, 129, persist=True)
            self.assertTrue(initial["checkpoint_saved"])
            decoded = []
            real_rows = SealedHistory._rows
            def block(archive, index, check_cancelled=None):
                decoded.append(index)
                return real_rows(archive, index, check_cancelled)
            with patch.object(SealedHistory, "_rows", block):
                restored = self.result(worker, 129)
            self.assertEqual(restored["checkpoint_cursor"], 129)
            self.assertEqual(restored["processed"], 0)
            self.assertEqual(restored["frame_sha256"], initial["frame_sha256"])
            self.assertEqual(decoded, [1, 0])

    def test_stale_checkpoint_lookup_does_not_read_its_archive_anchor(self):
        reads = []
        history = self.history
        @contextmanager
        def track(check):
            with history.open_history(check) as lease:
                original = lease.iter_rows
                def rows(first, end):
                    reads.append((first, end))
                    return original(first, end)
                lease.iter_rows = rows
                yield lease
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=replace(history, open_history=track),
                                    checkpoint_store=store)
            self.assertTrue(self.result(worker, 129, persist=True)["checkpoint_saved"])
            self.assertTrue(self.result(worker, 257, persist=True)["checkpoint_saved"])
            expected = self.result(worker, 260)
            reads.clear()
            get = store.get
            attempts = []
            def stale(route, cursor, **kwargs):
                attempts.append(cursor)
                if cursor == 257:
                    raise ValueError("checkpoint retired after listing")
                return get(route, cursor, **kwargs)
            with patch.object(store, "get", stale):
                recovered = self.result(worker, 260)
            self.assertEqual(attempts, [257, 129])
            self.assertEqual(recovered["checkpoint_cursor"], 129)
            self.assertEqual(recovered["frame_sha256"], expected["frame_sha256"])
            self.assertEqual(len(reads), 2)
            self.assertNotIn((FIRST + 256 * PERIOD, FIRST + 257 * PERIOD), reads)

    def test_sealed_replay_reuses_decimals_without_changing_exact_frame(self):
        worker = ReplayProtocol(history_provider=self.history)
        original = strategy_replay._bar
        with patch.object(backtest, "_price", wraps=backtest._price) as uncached:
            def uncached_bar(row, start, period, **_):
                return original(row, start, period, parse_price=uncached)
            with patch.object(strategy_replay, "_bar", uncached_bar):
                reference = self.result(worker, 139)
            self.assertEqual(uncached.call_count, 139 * 5)
        with patch.object(backtest, "_price", wraps=backtest._price) as parsed:
            def observed_bar(row, start, period, *, parse_price=None):
                return original(row, start, period, parse_price=parse_price or parsed)
            with patch.object(strategy_replay, "_bar", observed_bar):
                frame = self.result(worker, 139)
            self.assertEqual(parsed.call_count, 20)
        self.assertEqual(frame, reference)

    def test_worker_never_requests_a_row_after_the_exact_reveal(self):
        observed = []
        authenticated = self.history

        @contextmanager
        def tracked(check):
            with authenticated.open_history(check) as lease:
                exact = lease.iter_rows

                def monitored(first, end):
                    observed.append((first, end))
                    for row in exact(first, end):
                        self.assertLessEqual(row.end_ms, FIRST + 139 * PERIOD)
                        yield row

                lease.iter_rows = monitored
                yield lease

        worker = ReplayProtocol(history_provider=replace(authenticated, open_history=tracked))
        real_rows = SealedHistory._rows
        decoded = []
        def tracked_block(archive, index, check_cancelled=None):
            decoded.append(index)
            return real_rows(archive, index, check_cancelled)
        with patch.object(SealedHistory, "_rows", tracked_block):
            frame = self.result(worker, 139)
        self.assertEqual(frame["processed"], 139)
        self.assertEqual(decoded, [0, 1])
        self.assertEqual(observed, [(FIRST, FIRST + 139 * PERIOD)])

    def test_indicator_is_rejected_before_strategy_replay_reads_or_checkpoints(self):
        observed = []
        authenticated = self.history
        @contextmanager
        def tracked(check):
            with authenticated.open_history(check) as lease:
                original = lease.iter_rows
                def rows(first, end):
                    observed.append((first, end))
                    return original(first, end)
                lease.iter_rows = rows
                yield lease
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=replace(authenticated, open_history=tracked),
                                    checkpoint_store=store)
            request = self.command(139, persist=True, source='//@version=6\nindicator("Not a strategy")\nplot(close)')
            variants = [
                request,
                request | {"command": "deep_replay_step", "direction": "backward",
                           "archive_sha256": authenticated.archive_sha256, "persist": False},
            ]
            for variant in variants:
                with self.subTest(command=variant["command"]):
                    reply = worker.handle(variant)
                    self.assertFalse(reply["ok"])
                    self.assertIn("requires a strategy", reply["error"]["message"])
                    self.assertNotIn("sealed_frame", reply)
                    self.assertEqual(observed, [])

    def test_no_mounted_authority_gaps_or_future_publish_nothing(self):
        commands = [
            (ReplayProtocol(), self.command(10)),
            (ReplayProtocol(history_provider=self.history), self.command(N + 1)),
            (ReplayProtocol(history_provider=self.history), self.command(20, generation=3)),
            (ReplayProtocol(history_provider=self.history), self.command(20, persist=True)),
            (ReplayProtocol(history_provider=self.archive("gap", self.rows[:17] + self.rows[18:])),
             self.command(139)),
        ]
        for worker, request in commands:
            reply = worker.handle(request)
            self.assertFalse(reply["ok"], reply)
            self.assertNotIn("sealed_frame", reply)

    def test_cancelled_sealed_replay_keeps_primary_status_if_archive_cursor_close_fails(self):
        history = self.history
        read = []
        closed = []

        @contextmanager
        def tracked(check):
            with history.open_history(check) as lease:
                original = lease.iter_rows
                def rows(first, end):
                    try:
                        for candle in original(first, end):
                            read.append(candle[0])
                            yield candle
                    finally:
                        closed.append(True)
                        raise ValueError("synthetic reader cleanup failure")
                lease.iter_rows = rows
                yield lease

        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=replace(history, open_history=tracked),
                                    checkpoint_store=store)
            reply = worker.handle(self.command(139, persist=True), cancelled=lambda: bool(read))
            self.assertFalse(reply["ok"])
            self.assertNotIn("sealed_frame", reply)
            self.assertEqual(reply["error"]["type"], "ReplayCancelled")
            self.assertEqual(read, [FIRST])
            self.assertEqual(closed, [True])

    def test_eof_cancel_preserves_durable_anchor_and_retry_matches_clean_origin(self):
        history = self.history
        anchor, target = 139, 145
        eof = []
        lease_closed = []

        @contextmanager
        def tracked(check):
            try:
                with history.open_history(check) as lease:
                    original = lease.iter_rows

                    def rows(first, end):
                        yield from original(first, end)
                        if (first, end) == (FIRST + anchor * PERIOD, FIRST + target * PERIOD):
                            eof.append(end)

                    lease.iter_rows = rows
                    yield lease
            finally:
                lease_closed.append(True)

        opts = dict(segment_span=128, binary_payload=True, compact_binary_delta=True)
        with ReplayCheckpointSegmentStore(self.checkpoints, **opts) as store:
            self.result(ReplayProtocol(history_provider=history, checkpoint_store=store),
                        anchor, persist=True)
            files = lambda: {p.name: p.read_bytes() for p in self.checkpoints.iterdir()
                             if p.is_file()}
            before = files()
            self.assertTrue(before)
            worker = ReplayProtocol(history_provider=replace(history, open_history=tracked),
                                    checkpoint_store=store)
            with patch.object(store, "put", wraps=store.put) as write:
                reply = worker.handle(self.command(target, persist=True),
                                      cancelled=lambda: bool(eof))
                write.assert_not_called()
            self.assertFalse(reply["ok"])
            self.assertEqual(reply["error"]["type"], "ReplayCancelled")
            self.assertNotIn("sealed_frame", reply)
            self.assertEqual(eof, [FIRST + target * PERIOD])
            self.assertEqual(lease_closed, [True])
            self.assertEqual(files(), before)

        # A fresh worker can still restore the previous durable checkpoint.
        with ReplayCheckpointSegmentStore(self.checkpoints, **opts) as store:
            retry = self.result(ReplayProtocol(history_provider=history, checkpoint_store=store),
                                target, persist=True)
            self.assertEqual((retry["checkpoint_cursor"], retry["processed"]),
                             (anchor, target - anchor))
            clean = self.result(ReplayProtocol(history_provider=history), target)
            self.assertEqual(retry["frame_sha256"], clean["frame_sha256"])

    def test_oversized_wire_reply_never_publishes_checkpoint(self):
        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128,
                binary_payload=True, compact_binary_delta=True) as store:
            worker = ReplayProtocol(history_provider=self.history, checkpoint_store=store)
            reference = self.result(worker, 139)
            # The frame alone fits; the actual versioned IPC envelope does not.
            wire_limit = len(encode(reference))
            with patch("runtime_probe.replay_worker.MAX_MESSAGE", wire_limit):
                with patch.object(store, "put", wraps=store.put) as write:
                    reply = worker.handle(self.command(139, persist=True))
            self.assertFalse(reply["ok"])
            self.assertNotIn("sealed_frame", reply)
            write.assert_not_called()
            self.assertIsNone(self.result(worker, 139)["checkpoint_cursor"])

    def test_rejected_lease_and_cancel_never_write_or_publish(self):
        authenticated = self.history

        @contextmanager
        def loses_grant(check):
            with authenticated.open_history(check) as lease:
                yield lease
            raise ValueError("owner authentication lost")

        with ReplayCheckpointSegmentStore(self.checkpoints, segment_span=128) as store:
            worker = ReplayProtocol(history_provider=replace(authenticated, open_history=loses_grant),
                                    checkpoint_store=store)
            rejected = worker.handle(self.command(139, persist=True))
            self.assertFalse(rejected["ok"])
            self.assertNotIn("sealed_frame", rejected)
            self.assertFalse(list(self.checkpoints.glob("*.tlp")))
            worker = ReplayProtocol(history_provider=authenticated, checkpoint_store=store)
            polls = 0

            def cancel():
                nonlocal polls
                polls += 1
                return polls > 10

            rejected = worker.handle(self.command(139, persist=True), cancelled=cancel)
            self.assertFalse(rejected["ok"])
            self.assertNotIn("sealed_frame", rejected)
            self.assertFalse(list(self.checkpoints.glob("*.tlp")))
