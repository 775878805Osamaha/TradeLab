"""Documented literal Pine replacements and bounded formatted strings."""
import unittest

from pine_frontend import PineError
from pine_primitives import MAX_STRING, call_string
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime


CODE = """indicator("String report")
word = str.replace(replacement="مص",source="موجة|موجة|موجة",target="موجة",occurrence=1)
symbols = str.repeat(source="0",separator=".",repeat=bar_index+1)
tokens = str.replace_all("abc","","|")
log.info(str.format("{0}:{1}:{2}",word,symbols,tokens))
plot(str.length(symbols))
"""


def candle(i):
    return Bar(i * 60_000, (i + 1) * 60_000, 5, 5, 5, 5, 2)


class StringTransformTest(unittest.TestCase):
    def test_replace_occurrences_and_empty_boundaries_without_rescanning_output(self):
        for args, expected in [
            (("aaaaa", "aa", "!", 0), "!aaa"),
            (("aaaaa", "aa", "!", 1), "aa!a"),
            (("aaaaa", "aa", "!", 2), "aaaaa"),
            (("s", "s", "ss", 0), "ss"),
            (("r🟩t", "", "!", 3), "r🟩t!"),
            (("r🟩t", "", "!", 4), "r🟩t"),
            (("", "", "x", 0), "x"),
            (("◼", "", "مرحبا", 1), "◼مرحبا"),
        ]:
            with self.subTest(args=args):
                self.assertEqual(call_string("replace", args, {}), expected)
        self.assertEqual(call_string("replace", ("foo and foo", "foo", "bar"), {}),
                         "bar and foo")
        self.assertEqual(call_string("replace_all", ("a😀ب", "", "+"), {}),
                         "+a+😀+ب+")
        self.assertEqual(call_string("replace_all", ("", "", "+"), {}), "+")

    def test_scalar_limits_and_no_empty_iteration_blowup(self):
        self.assertEqual(call_string("repeat", ("", 2**63-1), {}), "")
        self.assertEqual(call_string("repeat", ("ا", 0, "-"), {}), "")
        self.assertEqual(call_string("repeat", ("", 3, "+"), {}), "++")
        self.assertEqual(call_string("repeat", ("a", MAX_STRING), {}),
                         "a" * MAX_STRING)
        self.assertEqual(call_string("replace", ("a", "z", "x", 2**63-1), {}), "a")
        for method, args in [
            ("repeat", ("xx", MAX_STRING)),
            ("repeat", ("a", 1, "x" * (MAX_STRING+1))),
            ("repeat", ("a", True)),
            ("repeat", ("a", -1)),
            ("replace", ("a", "a", "x", -1)),
            ("replace", ("a" * MAX_STRING, "", "x")),
            ("replace_all", ("a" * MAX_STRING, "", "x")),
        ]:
            with self.subTest(method=method, args=args[:2]), self.assertRaises(ValueError):
                call_string(method, args, {})

    def test_public_v5_v6_reports_use_dynamic_repetition_and_named_binding(self):
        for version in (5, 6):
            vm = PineRuntime(f"//@version={version}\n" + CODE)
            for i in range(3):
                tick = vm.step(candle(i))
                expected = ".".join(["0"] * (i+1))
                self.assertEqual(tick.logs, (f"موجة|مص|موجة:{expected}:|a|b|c|",))
                self.assertEqual(tick.plots[0][1], len(expected))
        bad = "//@version=6\nindicator(\"Invalid\")\nlog.info(str.repeat(\"s\", -1))"
        with self.assertRaisesRegex(PineError, "nonnegative"):
            PineRuntime(bad).step(candle(0))

    def test_replay_and_provisional_updates_keep_exact_report_and_resume(self):
        code = "//@version=6\n" + CODE
        historical, live, replay, resumed = (PineRuntime(code) for _ in range(4))
        for i in range(5):
            row = candle(i)
            live.step(row, mode="realtime", confirmed=False)
            witness = historical.step(row)
            live_done = live.step(row, mode="realtime")
            self.assertEqual(live_done.plots, witness.plots)
            self.assertEqual(live_done.logs, witness.logs)
            replay.chart_meta["chart.right_visible_bar_time"] = row.time
            next_tick = replay.step(row, mode="replay")
            self.assertEqual(next_tick.logs, witness.logs)
            if i == 2:
                state = capture(3, (("strings", replay),), (("strings", next_tick, None),))
                restore(state,3,(("strings",resumed),),row)
            elif i > 2:
                resumed.chart_meta["chart.right_visible_bar_time"] = row.time
                self.assertEqual(resumed.step(row,mode="replay"),next_tick)
