"""Public-synthetic source projections, not an original strategy or TV capture."""
from tempfile import TemporaryDirectory
import unittest

from pine_feed_context import FeedIdentity, RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime

MIN = 60_000


def bar(i, *, width=MIN, base=10):
    base += i * 4
    return Bar(i * width, (i + 1) * width, base + 1, base + 8, base - 2, base + 3, 1)


def formula(bar):
    return ((bar.high + bar.low) / 2.0,
            (bar.high + bar.low + bar.close) / 3.0,
            (bar.high + bar.low + bar.close + bar.close) / 4.0)


def values(tick):
    return tuple(value for _, value in tick.plots)


class PriceAverageTests(unittest.TestCase):
    def test_v5_v6_source_and_named_history_match_independent_ohlc_formulas(self):
        for version in (5, 6):
            text = f"""//@version={version}
indicator("Chart sources")
prior(int lookback) =>
    hlc3[lookback]
plot(hl2)
plot(hlc3)
plot(hlcc4)
plot(hlcc4[1])
plot(bar_index > 0 ? prior(1) : na)
"""
            runtime = PineRuntime(text)
            previous = (None,) * 3
            for index in range(8):
                current = bar(index)
                expected = formula(current)
                self.assertEqual(values(runtime.step(current)), expected + (previous[2], previous[1]))
                previous = expected
            self.assertEqual(runtime._price_inputs, ("hl2", "hlc3", "hlcc4"))
            self.assertEqual(PineRuntime('//@version=6\nindicator("No derived series")\nplot(close)')._price_inputs, ())

    def test_incomplete_realtime_update_does_not_append_source_history(self):
        runtime = PineRuntime('//@version=6\nindicator("Chart sources")\nplot(hlc3)\nplot(hlc3[1])')
        prior = bar(0)
        runtime.step(prior)
        open_bar = bar(1)
        adjusted = Bar(open_bar.time, open_bar.time_close, open_bar.open,
                       open_bar.high + 2, open_bar.low, open_bar.close + 1, 2)
        self.assertEqual(values(runtime.step(open_bar, mode="realtime", confirmed=False)),
                         (formula(open_bar)[1], formula(prior)[1]))
        self.assertEqual(values(runtime.step(adjusted, mode="realtime")),
                         (formula(adjusted)[1], formula(prior)[1]))
        self.assertEqual(values(runtime.step(bar(2))),
                         (formula(bar(2))[1], formula(adjusted)[1]))

    def test_replay_remote_fields_use_a_sealed_bar_and_rewind_preserves_history(self):
        script = """//@version=6
indicator("Confirmed source")
plot(request.security("X:B", "2", hlc3, lookahead=barmerge.lookahead_off))
plot(request.security("X:B", "2", hlcc4[1], lookahead=barmerge.lookahead_on))
plot(request.security("X:B", "2", ta.ema(hl2, 2)))
plot(hlcc4[1])
"""
        bars = tuple(bar(i) for i in range(10))
        feed = tuple(bar(i, width=2*MIN, base=900) for i in range(5))
        frozen = {("X:B", "2"): feed}
        session = PineReplaySession(bars, [ReplayScript("open", script, {"feeds": frozen})],
                                    symbol="X:A", timeframe="1", stride=8, max_checkpoints=4)
        ema = []
        for peer in feed:
            source_value = formula(peer)[0]
            ema.append((2.0 / 3.0) * source_value + (1.0 / 3.0) * ema[-1]
                       if ema else source_value)
        for cursor, now, with_offset in ((1, None, None), (2, 0, None), (3, 0, 0),
                                          (6, 2, 1), (3, 0, 0), (8, 3, 2)):
            tick = session.seek(cursor).scripts[0][1]
            rendered = values(tick)
            self.assertEqual(rendered[0], None if now is None else formula(feed[now])[1])
            self.assertEqual(rendered[1], None if with_offset is None else formula(feed[with_offset])[2])
            if now is None:
                self.assertIsNone(rendered[2])
            else:
                self.assertAlmostEqual(rendered[2], ema[now], places=10)
            self.assertEqual(rendered[3], None if cursor == 1 else formula(bars[cursor - 2])[2])
        forbidden = script.replace("hlcc4[1]", "hlcc4", 1)
        with self.assertRaisesRegex(PineError, "future"):
            PineRuntime(forbidden, feeds=frozen, chart_symbol="X:A", chart_timeframe="1").step(bars[0])

    def test_lower_tf_projects_each_admitted_intrabar_as_float(self):
        source = """//@version=6
indicator("Derived intrabar")
v = request.security_lower_tf("X:B", "1", hl2)
plot(array.get(v, 0))
plot(array.get(v, 1))
"""
        bars = [bar(i, base=17) for i in range(4)]
        model = PineRuntime(source, feeds={("X:B", "1"): bars},
                            chart_symbol="X:A", chart_timeframe="2")
        self.assertEqual(values(model.step(bar(0, width=2*MIN))),
                         (formula(bars[0])[0], formula(bars[1])[0]))

    def test_authenticated_reopen_continues_derived_price_history(self):
        source = """//@version=6
indicator("Derived checkpoint")
plot(ta.ema(hlc3, 4))
plot(hlcc4[3])
plot(hl2)
"""
        bars = [bar(i, base=73) for i in range(83)]
        scripts = [ReplayScript("case", source)]

        def open_session(store):
            return PineReplaySession(bars, scripts, symbol="X:A", timeframe="1",
                                     stride=8, max_checkpoints=0,
                                     checkpoint_store=store)

        with TemporaryDirectory() as path:
            with ReplayCheckpointStore(path) as store:
                writer = open_session(store)
                expected_middle = writer.seek(37).scripts
                self.assertGreater(writer.persist_checkpoint(), 0)
                expected_end = writer.seek(83).scripts
            with ReplayCheckpointStore(path) as store:
                reader = open_session(store)
                restored = reader.seek(37)
                self.assertEqual(reader.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(restored.processed_bars, 0)
                self.assertEqual(restored.scripts, expected_middle)
                self.assertEqual(reader.seek(83).scripts, expected_end)

    def test_live_remote_average_uses_explicit_observation_not_final_future_value(self):
        source = """//@version=6
indicator("Remote developing input")
plot(request.security("X:B", "2", hlc3))
plot(request.security("X:B", "2", hlc3[1]))
"""
        sealed = bar(0, width=2*MIN, base=900)
        future = bar(1, width=2*MIN, base=9900)
        chart = bar(2)
        active = Bar(2*MIN, 4*MIN, 21, 29, 20, 25, 3)
        runtime = PineRuntime(source, feeds={("X:B", "2"): [sealed, future]},
                              chart_symbol="X:A", chart_timeframe="1")
        tick = runtime.step(chart, mode="realtime", confirmed=False, request_context=RequestContext("realtime"),
                            request_observation=RequestObservation(
                                2*MIN+1000, {FeedIdentity("X:B", 2*MIN): active}))
        self.assertEqual(values(tick), (formula(active)[1], formula(sealed)[1]))


if __name__ == "__main__":
    unittest.main()
