import operator
import unittest

from pine_frontend import PineError, Token
from pine_primitives import PineColor
from pine_runtime import PineRuntime, binary, number
from test_pine_runtime import bar, script


class EvaluatorPlanStage25Tests(unittest.TestCase):
    def test_comparison_matches_reference_matrix(self):
        token = Token("op", "<", 1, 1)
        ops = {"<": operator.lt, "<=": operator.le, ">": operator.gt,
               ">=": operator.ge, "==": operator.eq, "!=": operator.ne}
        values = (None, False, True, float("nan"), float("inf"), -(2**63)-1, -(2**63),
                  -1, 0, 2**63-1, 2**63, 0.0, -0.0, 1.23456789001,
                  1.23456789011, "x", "y", PineColor(1, 2, 3, 4))
        for op, compare in ops.items():
            for a in values:
                for b in values:
                    if a is None or b is None:
                        expected = False
                    elif number(a) and number(b):
                        expected = (compare(round(float(a), 9), round(float(b), 9))
                                    if type(a) is float or type(b) is float else compare(a, b))
                    elif type(a) is type(b) and type(a) in (bool, str, PineColor) and op in ("==", "!="):
                        expected = compare(a, b)
                    else:
                        with self.assertRaisesRegex(PineError, "unsupported comparison operand types"):
                            binary(op, a, b, token)
                        continue
                    self.assertIs(binary(op, a, b, token), expected)

    def test_parameter_history_isolated_from_named_default_and_other_callsite(self):
        bindings = """prior(x, scale=2) => nz(x[1], 0)*scale
plot(prior(close, 3))
plot(prior(close+1))
plot(prior(x=close+2,scale=4))
plot(nz(close[1],0))
"""
        for version in (5, 6):
            with self.subTest(version=version):
                runtime = PineRuntime(script(bindings).replace("//@version=6", f"//@version={version}"))
                self.assertEqual([value for _, value in runtime.step(bar()).plots], [0, 0, 0, 0])
                self.assertEqual([value for _, value in runtime.step(bar(1, close=11)).plots], [30, 22, 48, 10])
                self.assertEqual([value for _, value in runtime.step(bar(2, close=12)).plots], [33, 24, 52, 11])
                self.assertEqual(list(runtime.history["close"]), [12])
                self.assertEqual(len(runtime.local_history), 3)
                self.assertTrue(all(len(history) == 1 for history in runtime.local_history.values()))

    def test_provisional_parameter_history_does_not_leak_into_close(self):
        runtime = PineRuntime(script("prior(x) => nz(x[1], 0)\nplot(prior(close))"))
        runtime.step(bar())
        snapshot = tuple(tuple(history) for history in runtime.local_history.values())
        preview = runtime.step(bar(1, close=11), mode="realtime", confirmed=False)
        self.assertEqual([value for _, value in preview.plots], [10])
        self.assertEqual(tuple(tuple(history) for history in runtime.local_history.values()), snapshot)
        result = runtime.step(bar(1, close=11), mode="realtime")
        self.assertEqual(result.plots, preview.plots)
        self.assertEqual(tuple(tuple(history) for history in runtime.local_history.values()), ((11,),))

    def test_input_plan_observes_site_override_and_keeps_validation(self):
        from unittest.mock import patch
        from pine_runtime import call_input
        source = script("""string groupName = "Shared"
n = input.int(3, "Length", options=[2,3,4], group=groupName)
plot(n)
""")
        runtime = PineRuntime(source)
        with patch("pine_runtime.call_input", wraps=call_input) as validator:
            self.assertEqual([value for _, value in runtime.step(bar()).plots], [3])
            self.assertEqual([value for _, value in runtime.step(bar(1)).plots], [3])
            self.assertEqual(validator.call_count, 1)
            runtime.inputs["Length"] = 2
            self.assertEqual([value for _, value in runtime.step(bar(2)).plots], [2])
            self.assertEqual(validator.call_count, 2)
            location = next(iter(runtime._literal_input_cache.values()))[0]
            runtime.inputs[location] = 9
            with self.assertRaisesRegex(PineError, "input outside"):
                runtime.step(bar(3))
            self.assertEqual(runtime.count, 3)
            del runtime.inputs[location]
            self.assertEqual([value for _, value in runtime.step(bar(3)).plots], [2])

    def test_function_plans_survive_fork_and_deepcopy(self):
        from copy import deepcopy
        from pine_replay_session import _fork_engine
        runtime = PineRuntime(script("prior(x) => nz(x[1], 0)\nplot(prior(close))"))
        runtime.step(bar())
        for clone in (_fork_engine(runtime), deepcopy(runtime)):
            self.assertEqual([value for _, value in clone.step(bar(1, close=11)).plots], [10])
        self.assertEqual(runtime.count, 1)

    def test_native_call_dispatch_yields_to_local_receiver_in_both_versions(self):
        for root, method, expected in (("ta", "sma", 42), ("math", "sum", 42)):
            source = script(f"""type Shadow
    int v
method {method}(Shadow self, float ignored, int count) => self.v + count
Shadow {root} = Shadow.new(40)
plot({root}.{method}(close, 2))
""")
            for version in (5, 6):
                with self.subTest(root=root, version=version):
                    r = PineRuntime(source.replace("//@version=6", f"//@version={version}"))
                    self.assertEqual(r.step(bar()).plots, (("Plot", expected),))
                    self.assertEqual(r.ta, {})

    def test_direct_ta_route_preserves_dynamic_length_and_implicit_source(self):
        source = script("""n=bar_index % 2 + 2
plot(ta.highest(n))
plot(math.sum(close, 2))
""")
        for version in (5, 6):
            r = PineRuntime(source.replace("//@version=6", f"//@version={version}"))
            got = [r.step(bar(i, close=9+i, high=14+i)).plots for i in range(5)]
            self.assertEqual(got, [
                (("Plot", None), ("Plot", None)),
                (("Plot", None), ("Plot", 19.0)),
                (("Plot", 16), ("Plot", 21.0)),
                (("Plot", 17), ("Plot", 23.0)),
                (("Plot", 18), ("Plot", 25.0)),
            ])

    def test_direct_ta_error_keeps_prior_transaction_uncommitted(self):
        runtime = PineRuntime(script("plot(ta.sma(close, 0))"))
        with self.assertRaisesRegex(PineError, r"3:6: invalid or unsupported TA lookback"):
            runtime.step(bar())
        self.assertEqual(runtime.count, 0)
        self.assertEqual(runtime.ta, {})
