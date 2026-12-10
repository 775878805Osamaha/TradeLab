import unittest

from pine_feed_context import FeedAvailability, FeedIdentity, RequestContext
from pine_frontend import PineError
from pine_replay_session import PineReplaySession, ReplayCancelled, ReplayScript
from pine_runtime import Bar, PineRuntime


MIN = 60_000
IND = """//@version=6
indicator("Replay independent bounds", max_lines_count=2)
type Counter
    float value
var Counter bucket = Counter.new(0.0)
var line rail = line.new(bar_index, close, bar_index + 1, close, width=2)
bucket.value := bucket.value + close
line.set_y2(rail, close)
if bar_index % 4 == 0
    label.new(bar_index, low, "update")
plot(bucket.value, "total")
plot(ta.ema(close, 4), "ema")
plot(line.get_y2(rail), "last")
plot(barstate.islast ? 1 : 0, "dataset end")
"""
STRAT = """//@version=6
strategy("Paper overlay")
if bar_index % 6 == 0
    strategy.entry("replay", strategy.long, qty=1)
if bar_index % 6 == 3
    strategy.close("replay")
plot(strategy.equity)
"""
REMOTE = """//@version=6
indicator("Remote")
plot(request.security("X:B", "2", ta.sma(close, 2)), "peer")
"""


def bar(i, size=MIN):
    v = 200 + (i * 11) % 17
    return Bar(i * size, (i + 1) * size, v, v + 2, v - 2, v + 1, 1)


def create(bars, scripts, **kwargs):
    return PineReplaySession(bars, scripts, symbol="X:A", timeframe="1", **kwargs)


class ReplaySessionTests(unittest.TestCase):
    def setUp(self):
        self.bars = tuple(map(bar, range(70)))
        self.scripts = (ReplayScript("indicator", IND), ReplayScript("strategy", STRAT))

    def test_repeated_seeks_match_full_execution_geometry_and_strategy(self):
        base = {}
        engines = [PineRuntime(s.source, chart_symbol="X:A", chart_timeframe="1", audit_strategy=True) for s in self.scripts]
        for i, row in enumerate(self.bars):
            ticks = [engine.step(row, mode="replay", dataset_last=i == len(self.bars) - 1) for engine in engines]
            base[i + 1] = (tuple((s.key, tick, e.last_strategy_receipt)
                                for s, tick, e in zip(self.scripts, ticks, engines)), engines[0].drawings.visible())
        replay = create(self.bars, self.scripts, stride=8, max_checkpoints=4)
        for target in (1, 8, 9, 38, 70, 55, 3, 16, 32, 31, 30, 62, 70):
            frame = replay.seek(target)
            self.assertEqual((frame.scripts, replay.drawings("indicator")), base[target])
            self.assertLessEqual(len(replay._checkpoints), 4)
        self.assertEqual(replay.seek(0).scripts, ())
        self.assertEqual(replay.forward().scripts, base[1][0])
        self.assertEqual(replay.backward().cursor, 0)

    def test_checkpoints_reduce_reexecuted_prefix(self):
        replay = create(self.bars, self.scripts, stride=8, max_checkpoints=8)
        replay.seek(64)
        result = replay.seek(45)
        self.assertEqual((result.checkpoint_cursor, result.processed_bars), (40, 5))
        self.assertEqual(replay.forward().processed_bars, 1)
        self.assertEqual(replay.seek(46).processed_bars, 0)

    def test_externally_cancelled_partial_batch_recovers_published_frame(self):
        replay = create(self.bars, self.scripts, stride=8)
        published = replay.seek(17)
        calls = iter([False, False, False, True])
        with self.assertRaises(ReplayCancelled):
            replay.seek(25, cancelled=lambda: next(calls))
        self.assertEqual(replay.cursor, 17)
        self.assertEqual(replay.seek(17).scripts, published.scripts)

    def test_causal_remote_expressions_and_availability_across_restore(self):
        opts = {"feeds": {("X:B", "2"): list(bar(i, 2 * MIN) for i in range(35))}}
        ctx = RequestContext("replay","session","one", {FeedIdentity("X:B",2*MIN): (
            FeedAvailability(32*MIN, 40*MIN, "unavailable"),)})
        s = ReplayScript("remote", REMOTE, opts)
        replay = create(self.bars, [s], stride=8, max_checkpoints=8, request_context=ctx)
        reference = PineRuntime(REMOTE, chart_timeframe="1",chart_symbol="X:A",**opts)
        rows = [reference.step(b, mode="replay", dataset_last=i==69, request_context=ctx)
                for i, b in enumerate(self.bars)]
        for n in (70, 33, 48, 36, 40, 41, 66, 70):
            self.assertEqual(replay.seek(n).scripts[0][1], rows[n-1])
        self.assertIsNone(dict(rows[33].plots)["peer"])
        self.assertIsNotNone(dict(rows[49].plots)["peer"])

    def test_unoffset_higher_timeframe_lookahead_fails_closed(self):
        src = REMOTE.replace('ta.sma(close, 2))', 'close, lookahead=barmerge.lookahead_on)')
        script = ReplayScript("invalid", src, {"feeds": {("X:B","2"): [bar(0,2*MIN)]}})
        replay = create(self.bars, [script])
        with self.assertRaisesRegex(PineError, "future"):
            replay.forward()
        self.assertEqual(replay.cursor, 0)

    def test_clock_speed_pause_seek_and_end(self):
        replay = create(self.bars, self.scripts, stride=8)
        replay.resume(now=0, speed=4)
        self.assertIsNone(replay.play_due(now=0.24))
        self.assertEqual(replay.play_due(now=0.25).cursor, 1)
        self.assertEqual(replay.play_due(now=1).cursor, 4)
        replay.pause()
        self.assertIsNone(replay.play_due(now=2))
        replay.seek(69)
        replay.resume(now=2, speed=1)
        self.assertEqual(replay.play_due(now=3).cursor, 70)
        self.assertFalse(replay.running)
        with self.assertRaisesRegex(PineError, "monotonic"):
            replay.play_due(now=1)

    def test_run_failure_does_not_publish_other_script_partial_advance(self):
        invalid = """//@version=6
indicator("fails at row 2")
a = array.new<float>()
if bar_index == 1
    array.get(a, 0)
plot(close)
"""
        replay = create(self.bars, (self.scripts[0], ReplayScript("error",invalid)))
        first = replay.forward()
        with self.assertRaises(PineError):
            replay.forward()
        self.assertEqual(first.scripts, replay.seek(1).scripts)

    def test_failed_output_validation_leaves_cursor_drawings_and_cache_unpublished(self):
        replay = create(self.bars, self.scripts, stride=8)
        replay.seek(17)
        frame = replay.seek(17).scripts
        drawings = replay.drawings("indicator")
        cached = tuple(replay._checkpoints)

        def reject_result(result, candidate_drawings):
            self.assertEqual(result.cursor, 45)
            self.assertIn("indicator", candidate_drawings)
            raise PineError("oversized projection")

        with self.assertRaisesRegex(PineError, "oversized"):
            replay.seek(45, validate_result=reject_result)
        self.assertEqual(replay.cursor, 17)
        self.assertEqual(tuple(replay._checkpoints), cached)
        self.assertEqual(replay.drawings("indicator"), drawings)
        self.assertEqual(replay.seek(17).scripts, frame)

    def test_actual_cache_budget_evicts_checkpoints_without_losing_state(self):
        replay = create(self.bars, self.scripts, stride=8, max_checkpoints=8)
        replay.seek(8)
        weight = replay._checkpoint_weights[8].standalone
        budget = weight * 2
        capped = create(self.bars, self.scripts, stride=8, max_checkpoints=8,
                        checkpoint_cache_bytes=budget)
        capped.seek(64)
        count, used, limit = capped.checkpoint_cache
        self.assertLess(count, 8)
        self.assertTrue(0 < used <= limit == budget)
        uncached = create(self.bars, self.scripts, stride=8, checkpoint_cache_bytes=0)
        for target in (63, 42, 2, 22, 70):
            self.assertEqual(capped.seek(target).scripts, uncached.seek(target).scripts)
        self.assertEqual(uncached.checkpoint_cache, (0, 0, 0))
        with self.assertRaisesRegex(PineError, "budget"):
            create(self.bars, self.scripts, checkpoint_cache_bytes=-1)

    def test_two_thousand_seeded_multi_script_replay_transitions(self):
        from random import Random
        scripts = self.scripts + (ReplayScript("indicator-two", IND),
                                  ReplayScript("strategy-two", STRAT))
        replay = create(self.bars, scripts, stride=8, max_checkpoints=4)
        reference = create(self.bars, scripts, max_checkpoints=0)
        # Cache only immutable output receipts in the oracle; the oracle's
        # engines process each bar in sequence without any state restoration.
        snapshots = {0: reference.seek(0).scripts}
        for cursor in range(1, 71):
            snapshots[cursor] = reference.forward().scripts
        rng = Random(1416)
        for _ in range(2000):
            before = replay.cursor
            operation = rng.randrange(4)
            if operation == 0:
                result = replay.forward()
                self.assertEqual(result.cursor, min(before + 1, 70))
            elif operation == 1:
                result = replay.backward()
                self.assertEqual(result.cursor, max(before - 1, 0))
            else:
                target = rng.randrange(71)
                result = replay.seek(target)
                self.assertEqual(result.cursor, target)
            self.assertEqual(result.scripts, snapshots[result.cursor])
            self.assertLessEqual(replay.checkpoint_cache[0], 4)
            self.assertLessEqual(replay.checkpoint_cache[1], replay.checkpoint_cache[2])

    def test_rewind_before_first_checkpoint_reuses_unstepped_seed_feeds(self):
        opts = {"feeds": {("X:B", "2"): list(bar(i, 2 * MIN) for i in range(35))}}
        replay = create(self.bars, [ReplayScript("remote", REMOTE, opts)],
                        stride=8, max_checkpoints=1)
        early = replay.seek(7).scripts
        later = replay.seek(48).scripts
        seed = replay._seed[0][1]
        self.assertEqual(seed.count, 0)
        self.assertFalse(seed.remote_contexts)
        self.assertEqual(replay.seek(7).scripts, early)
        self.assertEqual(replay._engine[0][1].count, 7)
        active_feed = replay._engine[0][1].feeds[("X:B", 2 * MIN)]
        self.assertIs(active_feed, seed.feeds[("X:B", 2 * MIN)])
        self.assertEqual(replay.seek(48).scripts, later)
        self.assertEqual(seed.count, 0)
        self.assertFalse(seed.remote_contexts)

    def test_right_visible_time_is_derived_from_consumed_bar_not_target_or_source_tail(self):
        script = ReplayScript("viewport", """//@version=6
indicator("Causal viewport")
var int future_count = 0
if chart.right_visible_bar_time > time
    future_count += 1
plot(future_count, "future")
plot(chart.right_visible_bar_time, "visible")
""")
        replay = create(self.bars, [script], stride=8)
        for target in (64, 16, 17, 31, 61, 8, 70):
            frame = replay.seek(target)
            fields = dict(frame.scripts[0][1].plots)
            self.assertEqual(fields, {"future": 0, "visible": self.bars[target - 1].time})
        with self.assertRaisesRegex(PineError, "session-owned"):
            create(self.bars, [ReplayScript("invalid", script.source,
                    {"right_visible_bar_time": self.bars[-1].time})])

    def test_tables_restore_cells_without_leaking_later_mutations(self):
        source = """//@version=6
indicator("Causal table")
var table history = table.new(position.top_right, 1, 1)
table.cell(history, 0, 0, str.tostring(chart.right_visible_bar_time))
"""
        replay = create(self.bars, [ReplayScript("tables", source)], stride=8)
        for target in (1, 64, 8, 51, 16, 63):
            replay.seek(target)
            actual = replay.tables("tables")
            self.assertEqual(actual[0]["cells"][0]["text"], str(self.bars[target - 1].time))
        replay.seek(0)
        self.assertEqual(replay.tables("tables"), [])

    def test_perturbed_future_chart_and_remote_values_cannot_change_prior_seeks(self):
        from dataclasses import replace
        src = """//@version=6
indicator("Cross-symbol causal invariance")
plot(request.security("X:B", "2", close, lookahead=barmerge.lookahead_off), "seal")
plot(request.security("X:B", "2", close[1], lookahead=barmerge.lookahead_on), "lag")
plot(chart.right_visible_bar_time, "edge")
"""
        end = self.bars[34].time_close

        def changed(b, eligible):
            return replace(b, open=b.open + 1000, close=b.close + 1000,
                           high=b.high + 1000, low=b.low + 1000) if eligible else b

        feed = tuple(bar(i, 2 * MIN) for i in range(35))
        rival = tuple(changed(b, b.time_close > end) for b in feed)
        altered = tuple(changed(b, b.time >= end) for b in self.bars)
        a = create(self.bars, [ReplayScript("check", src, {"feeds": {("X:B", "2"): feed}})], stride=8)
        b = create(altered, [ReplayScript("check", src, {"feeds": {("X:B", "2"): rival}})], stride=8)
        self.assertNotEqual(a.seek(70).scripts, b.seek(70).scripts)
        for cursor in (35, 11, 32, 34, 33, 5, 29, 35):
            self.assertEqual(a.seek(cursor).scripts, b.seek(cursor).scripts)

    def test_checkpoint_shares_sealed_observed_feed_geometry_not_calculated_values(self):
        opts = {"observed_feeds": {("X:B", "2"): [bar(i, 2 * MIN) for i in range(35)]}}
        src = REMOTE + '\nplot(request.security("X:B","2",close), "sealed")\n'
        replay = create(self.bars, [ReplayScript("clock", src, opts)], stride=8, max_checkpoints=8)
        early = replay.seek(8).scripts
        active = replay._engine[0][1]
        seed = replay._checkpoints[8][0][0][1]
        self.assertEqual(active.remote_series, {})
        self.assertIsNot(active.remote_series, seed.remote_series)
        self.assertIs(active.feeds[("X:B", 2 * MIN)], seed.feeds[("X:B", 2 * MIN)])
        child, prefix = next(iter(active.remote_contexts.values()))
        saved_child, saved_prefix = next(iter(seed.remote_contexts.values()))
        self.assertIsNot(saved_child, child)
        self.assertIsNot(prefix, saved_prefix)
        self.assertIsNot(prefix._value_prefix, saved_prefix._value_prefix)
        self.assertIs(saved_prefix.samples, prefix.samples)
        self.assertIs(saved_prefix._closes, prefix._closes)
        replay.seek(21)
        self.assertGreater(len(prefix._value_prefix), len(saved_prefix._value_prefix))
        self.assertEqual(replay.seek(8).scripts, early)

    def test_byte_budget_charges_shared_sealed_context_once_but_distinct_entries_in_full(self):
        from pine_replay_session import _retained_bytes
        long_feed = [bar(i, 2 * MIN) for i in range(2048)]
        opts = {"observed_feeds": {("X:B", "2"): long_feed}}
        src = REMOTE + '\nplot(request.security(ticker.heikinashi("X:B"),"2",close), "transformed")\n'
        scripts = [ReplayScript("peer", src, opts)]
        scout = create(self.bars, scripts, stride=8, max_checkpoints=8)
        scout.seek(64)
        w = scout._checkpoint_weights
        weights = list(w.values())
        self.assertEqual(len(weights), 8)
        identities = [dict(item.shared) for item in weights]
        self.assertTrue(identities[0])
        self.assertTrue(all(item == identities[0] for item in identities))
        full_shared = sum(identities[0].values())
        budget = sum(item.exclusive for item in weights) + full_shared
        self.assertEqual(_retained_bytes(weights), budget)
        self.assertGreater(sum(item.standalone for item in weights), budget)

        budget += 16_384  # CPython instance dictionaries may shrink as keys become shared.
        bounded = create(self.bars, scripts, stride=8, max_checkpoints=8,
                         checkpoint_cache_bytes=budget)
        bounded.seek(64)
        count, used, limit = bounded.checkpoint_cache
        self.assertEqual(count, 8)
        self.assertTrue(0 < used <= limit == budget)
        for target in (31, 15, 55, 8, 33, 69):
            self.assertEqual(bounded.seek(target).scripts, scout.seek(target).scripts)
            self.assertLessEqual(bounded.checkpoint_cache[1], budget)

        # Identical values from an independently constructed market route do
        # not imply shared storage; both sealed objects incur their own bill.
        another = create(self.bars, scripts, stride=8)
        another.seek(8)
        other = another._checkpoint_weights[8]
        self.assertTrue(dict(other.shared).keys().isdisjoint(identities[0]))
        self.assertEqual(_retained_bytes((other, weights[0])), other.standalone + weights[0].standalone)
