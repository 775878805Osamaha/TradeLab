"""Bounded v5/v6 migration witnesses, including native numeric/compiler cases."""
from pathlib import Path
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime


def run(version, source):
    runtime = PineRuntime(f'//@version={version}\nindicator("v{version}")\n{source}')
    out = runtime.step(Bar(0, 60_000, 2, 4, 1, 3, 9))
    return runtime, out


class DialectTests(unittest.TestCase):
    def test_tradingview_pine_log_dialects(self):
        folder = Path(__file__).parent / "pine" / "probes"
        expected = {5: "OMXPINE17|5|2|2.5|255|137|235",
                    6: "OMXPINE17|6|2.5|2.5|242|153|216"}
        for version, row in expected.items():
            with self.subTest(version=version):
                engine = PineRuntime((folder / f"dialect_stage17_v{version}.pine").read_text())
                witness = engine.step(Bar(0,60000,2,4,1,3,9), last_confirmed_history=True)
                # Native str.tostring renders integer-valued floats with no decimal suffix.
                prefix, dialect, *cells = witness.logs[0].split("|")
                ref_prefix, ref_dialect, *ref_cells = row.split("|")
                self.assertEqual((prefix,dialect),(ref_prefix,ref_dialect))
                self.assertEqual([float(v) for v in cells], [float(v) for v in ref_cells])
                with self.assertRaisesRegex(PineError,"non-dynamic"):
                    compile_pine((folder / f"dialect_stage17_v{version}_negative.pine").read_text())


    def test_transitive_immutable_const_divisions(self):
        code = 'int n = 1 + 4\nint d = 2\nint alias = n\nplot(alias / d)'
        self.assertEqual(run(5, code)[1].plots, (("Plot", 2),))
        self.assertEqual(run(6, code)[1].plots, (("Plot", 2.5),))

    def test_mutable_and_input_values_are_not_const_flow_candidates(self):
        code = 'int n = 5\nint d = 2\nplot(n / d)\nn := 6\ni = input.int(2)\nplot(5 / i)'
        self.assertEqual(run(5, code)[1].plots, (("Plot", 2.5), ("Plot", 2.5)))
        scope = 'int n = 2\nf(int n) => 5 / n\nplot(f(2))'
        self.assertEqual(run(5, scope)[1].plots, (("Plot", 2.5),))

    def test_non_dynamic_request_rejects_eventual_rebinding(self):
        body = 'string feed = "BINANCE:ETHUSDT"\nplot(request.security(feed,"60",close))\nfeed := "BINANCE:BTCUSDT"'
        for v in (5, 6):
            with self.subTest(version=v), self.assertRaisesRegex(PineError, "non-dynamic"):
                compile_pine(f'//@version={v}\nindicator("x",dynamic_requests=false)\n{body}')
        compile_pine('//@version=6\nindicator("x")\n'+body)

    def test_versioned_palette_and_default_label_text(self):
        src = 'plot(color.r(color.red))\nplot(color.g(color.teal))\nplot(color.g(color.yellow))\nlabel.new(0, close, "text")'
        for v, colors, label in ((5, (255, 137, 235), "color.black"), (6, (242,153,216), "color.white")):
            with self.subTest(version=v):
                engine, out = run(v,src)
                self.assertEqual(tuple(x for _,x in out.plots),colors)
                self.assertEqual(engine.drawings.visible()[0]["textcolor"],label)

    def test_explicit_label_color_wins_in_both_overloads(self):
        src = '''label.new(0, close, "explicit", xloc.bar_index, yloc.price, color.red, label.style_label_down, color.yellow)
p = chart.point.from_index(bar_index, close)
label.new(p, "point", xloc.bar_index, yloc.price, color.red, label.style_label_down, color.yellow)'''
        for v, color in ((5, "#FFEB3BFF"),(6, "#FDD835FF")):
            with self.subTest(version=v):
                engine, _ = run(v, src)
                self.assertEqual([d["textcolor"] for d in engine.drawings.visible()], [color,color])
