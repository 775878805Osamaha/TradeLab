from pathlib import Path
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime


def script(body):
    return '//@version=6\nindicator("subset")\n' + body


def bar(index=0, close=10, high=12, low=8, volume=20):
    return Bar(index * 60_000, (index + 1) * 60_000, 10, high, low, close, volume)


class FrontendTests(unittest.TestCase):
    def test_ast_and_source_span(self):
        p = compile_pine(script("float average = (open + close) / 2\nplot(average)"))
        self.assertEqual((p.statements[1].token.line, p.statements[1].expr.value), (3, "/"))
        self.assertEqual(p.statements[1].expr.args[0].value, "+")

    def test_indicator_header_with_named_overlay_and_drawing_limits(self):
        head = '//@version=6\nindicator("Ready", overlay=true, max_lines_count=500)'
        p = compile_pine(head + "\nplot(close)")
        self.assertEqual(dict(p.indicator_options), dict(title="Ready", overlay=True, max_lines_count=500))
        self.assertEqual(PineRuntime(head + "\nplot(close)").step(bar()).plots, (("Plot", 10),))
        for params in ('title="a", title="b"', '"a", other=3', '"a", overlay=1',
                       '"a", max_lines_count=501', '"a", overlay=true, "b"'):
            with self.assertRaises(PineError):
                compile_pine(f"//@version=6\nindicator({params})")

    def test_const_scalar_expression_and_no_runtime_qualifier(self):
        code = script("const int first = 1\nconst int second = first + 2\nplot(second)")
        self.assertEqual(PineRuntime(code).step(bar()).plots, (("Plot", 3),))
        for bad in ("const float x = close", "const int x = 1\nx := 2", "const x = 1"):
            with self.assertRaises(PineError):
                compile_pine(script(bad))

    def test_source_rejects_unsupported_before_execution(self):
        for code in ('x = request.security("X", "60", unknown_chart_variable)', 'if true\n    plot(1)',
                     'var map<array<int>,float> x = map.new<array<int>,float>()', 'x = close[invalidVar]',
                     'log.info(ghost)', 'x += 1', 'plot(1, title=close)',
                     'if 1', 'plot(plot(1))', 'x = close[-1]', 'x = close[5001]',
                     'x = close\nx = open', 'strategy("test")'):
            with self.subTest(code=code), self.assertRaises(PineError):
                compile_pine(script(code))

    def test_native_reference_scripts_source_compile(self):
        folder = Path(__file__).parent / "pine"
        for name in ("forever_model_capture.pine", "fractal_capture.pine"):
            with self.subTest(name=name):
                self.assertGreater(len(compile_pine((folder / name).read_text(encoding="utf-8")).statements), 100)

    def test_version_and_limits(self):
        for code in ("", script("var"), script("varip"), '//@version=4\nindicator("x")', "x=1\n" + script("plot(1)"),
                     script("x = " + "(1+" * 40 + "1" + ")" * 40),
                     script("x = " + "1+" * 130 + "1")):
            with self.subTest(code=code[:30]), self.assertRaises(PineError):
                compile_pine(code)


class RuntimeTests(unittest.TestCase):
    def test_scalars_ternary_precedence_v6_fraction(self):
        engine = PineRuntime(script('float x = 5/2 + 2*3\nbool ok = x > 8\nplot(ok ? x : 0, "score")'))
        self.assertEqual(engine.step(bar()).plots, (("score", 8.5),))

    def test_type_and_na_rules(self):
        e = PineRuntime(script('float x = na\nfloat y = na(x) ? nz(x, 3) : x\nplot(y)'))
        self.assertEqual(e.step(bar()).plots, (("Plot", 3.0),))
        for code in ('bool b = na', 'int x = 5/2', 'x = na', 'x = 1 ? 2 : 3',
                     'var int x = 1\nx := "bad"', 'plot(true)'):
            with self.subTest(code=code), self.assertRaises(PineError):
                PineRuntime(script(code)).step(bar())

    def test_strings_and_lazy_branching(self):
        src = 'string base = "early // not comment"\nlog.info(base + "\\nclose")\nplot(true or (1 / 0 > 2) ? 1 : 0)'
        self.assertEqual(PineRuntime(script(src)).step(bar()).logs, ("early // not comment\nclose",))

    def test_series_commits_values_and_returns_na_when_unavailable(self):
        e = PineRuntime(script('float spread = high - close\nplot(spread[1])\nplot(close[0])\nplot(barstate.isnew[1] ? 1 : 0)'))
        self.assertEqual(e.step(bar(0)).plots, (("Plot", None), ("Plot", 10), ("Plot", 0)))
        self.assertEqual(e.step(bar(1,11)).plots, (("Plot", 2.0), ("Plot", 11), ("Plot", 1)))

    def test_historical_and_replay_closed_input_agree_with_no_future_bars(self):
        code = script('var int k = 0\nk += 1\nplot(k)\nplot(nz(close[1]))\nplot(barstate.ishistory and barstate.isconfirmed ? 1 : 0)')
        a, b = PineRuntime(code), PineRuntime(code)
        for i in range(4):
            self.assertEqual(a.step(bar(i)), b.step(bar(i), mode="replay"))
        with self.assertRaises(PineError):
            b.step(bar(4), mode="replay", confirmed=False)

    def test_realtime_rollback_varip_commit_and_historical_prior_close(self):
        code = script('var int v = 0\nvarip int ip = 0\nv += 1\nip += 1\nplot(v, "v")\nplot(ip, "ip")\nplot(close[1], "prev")\nplot(barstate.isnew ? 1 : 0, "new")\nlog.info("same-tick-log")')
        e = PineRuntime(code)
        e.step(bar(0))
        a = e.step(bar(1), mode="realtime", confirmed=False)
        b = e.step(bar(1,11,volume=21), mode="realtime", confirmed=False)
        c = e.step(bar(1,12,volume=22), mode="realtime")
        d = e.step(bar(2), mode="realtime", confirmed=False)
        self.assertEqual([tuple(v for _,v in o.plots) for o in (a,b,c,d)],
                         [(2,2,10,1),(2,3,10,0),(2,4,10,0),(3,5,12,1)])
        self.assertEqual([o.bar_index for o in (a,b,c,d)], [1,1,1,2])
        self.assertEqual([o.confirmed for o in (a,b,c,d)], [False, False, True, False])
        self.assertEqual(a.logs + b.logs + c.logs, ("same-tick-log",)*3)

    def test_bad_update_does_not_advance_state(self):
        e = PineRuntime(script('varip int ticks = 0\nticks += 1\nplot(ticks)'))
        self.assertEqual(e.step(bar(), mode="realtime", confirmed=False).plots, (("Plot", 1),))
        for bad in (bar(1), bar(volume=19), bar(high=11), bar(close=float("nan"))):
            with self.assertRaises(PineError):
                e.step(bad, mode="realtime", confirmed=False)
        self.assertEqual(e.step(bar(volume=22), mode="realtime").plots, (("Plot", 2),))
        with self.assertRaises(PineError):
            e.step(bar(), mode="realtime")

    def test_rejected_expression_does_not_commit(self):
        e = PineRuntime(script('varip int ticks = 0\nticks += 1\nplot(close == 9 ? "bad" : ticks)'))
        with self.assertRaisesRegex(PineError, "numeric series"):
            e.step(bar(close=9), mode="realtime")
        self.assertEqual(e.step(bar(), mode="realtime").plots, (("Plot", 1),))

    def test_numeric_builtins(self):
        e = PineRuntime(script("plot(math.min(math.max(math.abs(-3), 2), 4))"))
        self.assertEqual(e.step(bar()).plots, (("Plot", 3),))


class MatrixFillReverseExecution(unittest.TestCase):
    def test_scoped_matrix_transform_executes_v5_and_v6(self):
        body = """var matrix<int> m = matrix.new<int>(2, 3, 0)
if bar_index == 0
    m.fill(7, 1, 2, 1, 3)
    matrix.reverse(m)
plot(m.get(0, 0) + 10 * m.get(0, 2) + 100 * m.get(1, 2))"""
        for version in (5, 6):
            with self.subTest(version=version):
                e = PineRuntime(f'//@version={version}\nindicator("matrix")\n{body}')
                self.assertEqual(e.step(bar()).plots, (("Plot", 7),))
                self.assertEqual(e.step(bar(1)).plots, (("Plot", 7),))

    def test_named_matrix_transforms_in_namespace_and_method_forms(self):
        body = """var matrix<int> m = matrix.new<int>(2, 3, 0)
getGrid() => m
if bar_index == 0
    m.fill(value=1, from_row=1)
    matrix.fill(id=m, value=7, from_column=1, to_column=2)
    getGrid().fill(value=3, from_row=1, from_column=2)
    matrix.reverse(id=m)
view = m.submatrix(from_column=1)
plot(view.get(0, 0) + 10 * view.get(0, 1) + 100 * view.get(1, 0) + 1000 * view.get(1, 1))"""
        for version in (5, 6):
            with self.subTest(version=version):
                e = PineRuntime(f'//@version={version}\nindicator("matrix")\n{body}')
                self.assertEqual(e.step(bar()).plots, (("Plot", 717),))
                self.assertEqual(e.step(bar(1)).plots, (("Plot", 717),))

    def test_named_matrix_call_diagnoses_invalid_arguments(self):
        for op, message in (
            ("m.fill(from_row=1)", "requires|missing"),
            ("m.fill(id=m, value=1)", "duplicate"),
            ("m.submatrix(unknown=1)", "unexpected|unknown"),
            ("matrix.reverse(id=1)", "PineMatrix"),
        ):
            with self.subTest(op=op), self.assertRaisesRegex(PineError, message):
                PineRuntime(script('m = matrix.new<int>(2, 3, 0)\n' + op)).step(bar())


if __name__ == "__main__":
    unittest.main()
