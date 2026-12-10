"""Documented dialect differences; local assertions, not native exports."""
from pathlib import Path
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime

PROBES = Path(__file__).parent / "pine" / "probes"


def sample(i, price=5):
    return Bar(i * 60000, (i + 1) * 60000, price, price+1, price-1, price, 10)


class VersionsStage16(unittest.TestCase):
    def test_v5_strict_logic_literal_division_and_frozen_loop_bound(self):
        expected = [
            "0|0|3|2|2.5|-1|0", "1|0|3|2|2.5|1|1", "2|1|3|2|2.5|0|1",
            "3|0|3|2|2.5|0|1", "4|1|3|2|2.5|0|1", "5|0|3|2|2.5|0|1",
        ]
        self.compare(5, expected)

    def test_v6_lazy_logic_fraction_and_live_loop_bound(self):
        expected = [
            "0|0|1|2.5|2.5|0|0", "1|0|1|2.5|2.5|1|1", "2|0|1|2.5|2.5|0|1",
            "3|0|1|2.5|2.5|0|1", "4|1|1|2.5|2.5|0|1", "5|0|1|2.5|2.5|0|1",
        ]
        self.compare(6, expected)

    def compare(self, version, expected):
        runtime = PineRuntime((PROBES / f"version_semantics_v{version}.pine").read_text())
        self.assertEqual(runtime.program.version, version)
        self.assertEqual([runtime.step(sample(i)).logs[0] for i in range(6)],
                         [f"S16V{version}|{row}" for row in expected])

    def test_version_directive_rejects_multiple_or_older(self):
        for prefix in ("//@version=4\n", "//@version=6\n//@version=5\n", ""):
            with self.subTest(prefix=prefix), self.assertRaises(PineError):
                compile_pine(prefix + 'indicator("x")\nplot(1)')

    def test_v5_signed_literal_division_truncates_towards_zero(self):
        runtime = PineRuntime('//@version=5\nindicator("x")\nplot(-5 / 2)\nplot(5 / -2)')
        self.assertEqual(runtime.step(sample(0)).plots, (("Plot", -2), ("Plot", -2)))

    def test_v5_bool_na_is_not_false_for_na_probes(self):
        runtime = PineRuntime('//@version=5\nindicator("x")\nbool a = na\n'
                              'plot(a ? 1 : 0)\nplot(na(a) ? 1 : 0)\nplot(nz(a,true) ? 1 : 0)')
        self.assertEqual(runtime.step(sample(0)).plots, (("Plot", 0), ("Plot", 1), ("Plot", 1)))

    def test_declared_request_mode_does_not_silently_accept_series_symbol(self):
        body = '\nstring ticker_id = bar_index % 2 == 0 ? "A:X" : "A:Y"\n' \
               'float result = request.security(ticker_id, "60", close)\nplot(result)'
        with self.assertRaisesRegex(PineError, "non-dynamic"):
            compile_pine('//@version=5\nindicator("x")' + body)
        with self.assertRaisesRegex(PineError, "non-dynamic"):
            compile_pine('//@version=6\nindicator("x", dynamic_requests=false)' + body)
        for version, header in ((5, 'indicator("x", dynamic_requests=true)'), (6, 'indicator("x")')):
            self.assertEqual(compile_pine(f'//@version={version}\n' + header + body).version, version)
        compile_pine('//@version=5\nindicator("x")\nsym = input.symbol("A:X")\n'
                     'plot(request.security(sym, "60", close))')


class TAAtomicSnapshotStage16(unittest.TestCase):
    def test_failed_and_provisional_updates_cannot_modify_committed_ta(self):
        runtime = PineRuntime('//@version=6\nindicator("atomic")\nx = ta.sma(close, 2)\n'
                              'if close == 99\n    log.info(close)\nplot(x)')
        self.assertIsNone(runtime.step(sample(0, 5)).plots[0][1])
        self.assertEqual(runtime.step(sample(1, 9), mode="realtime", confirmed=False).plots[0][1], 7)
        with self.assertRaisesRegex(PineError, "log.info"):
            runtime.step(Bar(60000, 120000, 9, 100, 8, 99, 11), mode="realtime", confirmed=False)
        self.assertEqual(runtime.step(Bar(60000,120000,9,11,7,7,11), mode="realtime").plots[0][1], 6)
        self.assertEqual(runtime.step(sample(2, 3)).plots[0][1], 5)
