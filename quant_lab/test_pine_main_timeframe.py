"""Main vs requested resolution uses TradingView's documented v6 semantics.

See the official Chart information and v6 migration guide. These are local
fixtures and do not claim a comparison with native Pine output.
"""
import unittest
from tempfile import TemporaryDirectory

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from test_pine_replay_session import create

MIN = 60_000
SOURCE = """//@version=6
indicator("Resolution")
string ctx = request.security("X:B", "2", timeframe.period + "/" + timeframe.main_period)
if not na(ctx)
    log.info(timeframe.period + "/" + timeframe.main_period + "|" + ctx)
"""


def bar(i, width=MIN):
    return Bar(i*width, (i+1)*width, 10, 11, 9, 10, 1)


class MainTimeframeTests(unittest.TestCase):
    def test_explicit_multiplier_obeys_version(self):
        for alias, expected in (("D","D"), ("1D","D"), ("W","W"),
                                ("1M","M"), ("2D","2D"), ("15","15")):
            for version in (5, 6):
                want = "1" + expected if version == 6 and len(expected) == 1 else expected
                with self.subTest(alias=alias, version=version):
                    source = f'//@version={version}\nindicator("Alias")\nlog.info(timeframe.period)'
                    vm = PineRuntime(source, chart_timeframe=alias)
                    self.assertEqual(vm.step(bar(0)).logs, (want,))

    def test_main_period_is_a_v6_name_even_when_indexed(self):
        for expr in ("timeframe.main_period", "timeframe.main_period[1]",
                     "timeframe.main_period[bar_index]"):
            with self.subTest(expr=expr), self.assertRaisesRegex(PineError, "requires Pine v6"):
                compile_pine(f'//@version=5\nindicator("Alias")\nlog.info({expr})')

    def test_main_period_and_current_feed_do_not_alias_in_nested_requests(self):
        for child in (SOURCE, SOURCE.replace(
                'timeframe.period + "/" + timeframe.main_period)',
                'request.security("X:C", "2", timeframe.period + "/" + timeframe.main_period))', 1)):
            vm = PineRuntime(child, chart_symbol="X:A", chart_timeframe="1",
                feeds={(s,"2"): [bar(i,2*MIN) for i in range(4)] for s in ("X:B","X:C")})
            self.assertEqual(vm.step(bar(0)).logs, ())
            self.assertEqual(vm.step(bar(1)).logs, ("1/1|2/1",))
            self.assertEqual(vm.step(bar(2)).logs, ("1/1|2/1",))

    def test_main_timeframe_can_select_a_nested_dataset(self):
        src = """//@version=6
indicator("Nested resolution")
string ctx = request.security("X:B", "2", request.security("X:C", timeframe.main_period, timeframe.period + "/" + timeframe.main_period))
if not na(ctx)
    log.info(ctx)
"""
        vm = PineRuntime(src, chart_symbol="X:A", chart_timeframe="1",
            feeds={("X:B","2"): [bar(i,2*MIN) for i in range(3)],
                   ("X:C","1"): [bar(i) for i in range(6)]})
        self.assertEqual(vm.step(bar(0)).logs, ())
        self.assertEqual(vm.step(bar(1)).logs, ("1/1",))

    def test_lower_context_uses_its_own_resolution_without_leaking_next_window(self):
        src = """//@version=6
indicator("Intrabar resolution")
array<string> children = request.security_lower_tf("X:B", "1", timeframe.period + "/" + timeframe.main_period + ":" + str.tostring(bar_index))
log.info(array.get(children, 0) + "|" + array.get(children, 1))
"""
        vm = PineRuntime(src, chart_symbol="X:A", chart_timeframe="2",
            feeds={("X:B","1"): [bar(i) for i in range(6)]})
        self.assertEqual(vm.step(bar(0,2*MIN)).logs, ("1/2:0|1/2:1",))
        self.assertEqual(vm.step(bar(1,2*MIN)).logs, ("1/2:2|1/2:3",))

    def test_missing_lower_feed_stays_an_empty_string_array_when_allowed(self):
        src = """//@version=6
indicator("Missing intrabars")
array<string> children = request.security_lower_tf("X:UNKNOWN", "1", timeframe.period + "/" + timeframe.main_period, ignore_invalid_symbol=true)
plot(array.size(children))
"""
        vm = PineRuntime(src, chart_symbol="X:A", chart_timeframe="2")
        self.assertEqual(vm.step(bar(0,2*MIN)).plots, (("Plot",0),))

    def test_durable_resume_keeps_main_period_in_requested_context(self):
        bars = tuple(bar(i) for i in range(32))
        feeds = {("X:B", "2"): [bar(i,2*MIN) for i in range(16)]}
        scripts = (ReplayScript("resolution", SOURCE, {"feeds": feeds}),)
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as store:
                a = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                a.seek(12)
                self.assertGreater(a.persist_checkpoint(), 0)
                expected = a.seek(23).scripts
            with ReplayCheckpointStore(root) as store:
                b = create(bars, scripts, checkpoint_store=store, max_checkpoints=0)
                self.assertEqual(b.seek(12).processed_bars, 0)
                self.assertEqual(b.checkpoint_restore_status, ("disk", 0))
                self.assertEqual(b.seek(23).scripts, expected)
