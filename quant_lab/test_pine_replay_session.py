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
