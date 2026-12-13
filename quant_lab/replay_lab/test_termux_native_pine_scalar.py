"""Exact differential tests for optional guarded scalar execution."""
import math
from pathlib import Path
import random
from struct import pack
from tempfile import TemporaryDirectory
from unittest import TestCase

from pine_frontend import PineError, Token
from pine_replay_checkpoint_binary import encode_binary
from pine_replay_checkpoint_codec import encode_graph
from pine_runtime import Bar, PineRuntime, binary
from pine_scalar_experiment import native_scalar_experiment
from termux_native_tape import _compile


class NativeScalarTests(TestCase):
    @classmethod
    def setUpClass(cls):
        tmp = TemporaryDirectory()
        cls.addClassCleanup(tmp.cleanup)
        cls.native = _compile(Path(__file__).with_name("native_pine_scalar.c"),
                              Path(tmp.name), host_smoke=True, module_name="_tl_pine_scalar")

    def same(self, native, reference):
        self.assertIs(type(native), type(reference))
        self.assertEqual(pack("!d", native) if type(native) is float else native,
                         pack("!d", reference) if type(reference) is float else reference)

    def test_native_arithmetic_differential_includes_edges_and_raw_float_bits(self):
        token = Token("op", "+", 1, 1)
        edge = (None, -(2**63), 2**63-1, -(2**53+1), 2**53+1, 0, 1, -1, 3, -7,
                -0.0, 0.0, 0.001, -3.5, 5e-324, 1e-320, -1e300, 1e300, math.pi)
        rng = random.Random(48)
        pairs = [(x, y) for x in edge for y in edge]
        pairs += [(rng.randrange(-(2**63), 2**63),
                   rng.randrange(-2**55, 2**55)) for _ in range(400)]
        pairs += [(math.ldexp(rng.random()-0.5, rng.randrange(-1020, 1021)),
                   math.ldexp(rng.random()-0.5, rng.randrange(-1020, 1021))) for _ in range(400)]
        for op in "+-*/%":
            model = self.native.make_plan(bytes((76, 0, 76, 1, ord(op), 0)), ("a", "b"), ())
            native_count = falls = 0
            for a, b in pairs:
                got = self.native.execute(model, {"a": a, "b": b})
                try:
                    expected = binary(op, a, b, token)
                except PineError:
                    self.assertIs(got, NotImplemented)
                    continue
                if got is NotImplemented:
                    falls += 1
                    continue
                self.same(got, expected)
                native_count += 1
            self.assertGreater(native_count, 500)
            if op in "*/%":
                self.assertGreater(falls, 0)

    def test_bytecode_dimensional_limits_and_guarded_values(self):
        compiler = self.native.make_plan
        for code, names, pool in (
            (b"+\x00", (), ()), (b"L\x01", ("one",), ()), (b"X\x00", (), ()),
            (b"L\x00L\x00", ("one",), ()), (b"C\x00", (), (True,)),
            (b"L\x00" * 33 + b"-\x00" * 32, ("one",), ()),
            (b"X", (), ()), (b"C\x00", (), (float("inf"),)),
        ):
            with self.subTest(code=code), self.assertRaisesRegex(ValueError, "bounded native scalar"):
                compiler(code, names, pool)
        plan = compiler(b"L\x00C\x00+\x00", ("x",), (1,))
        for env in ({}, {"x": []}, {"x": True}, {"x": "str"}, {"x": float("nan")}, {"x": 1 << 100}):
            self.assertIs(self.native.execute(plan, env), NotImplemented)
        self.assertEqual(self.native.execute(plan, {"x": 1}), 2)

    def test_v5_v6_lexical_realtime_state_and_checkpoint_bits(self):
        source = '''//@version={}
indicator("Differential numeric")
run(k) => ((k*2 - k%5)*0.43 + (close-open)*-0.2 + (high-low)) / 3
lot = bar_index % 7
slope = ((lot*9-lot%3)*2 + (close-open)*-0.8 + (high-low))*0.2
float gap = lot == 0 ? na : close
float p = ((gap - low)*3 + (open + gap)*-1) + 0.0
var int saved = 0
saved := ((saved + lot*9)%29) - 3
plan = (7/4 + 2)*4 - 1
plot(plan)
plot(run(close))
plot(slope)
plot(p)
plot(saved)
plot(ta.barssince(close < 100))
plot((ta.cum(close)*0.1 + 1) - 2)
'''
        def dump(out, runtime):
            return encode_binary(encode_graph((out, runtime.persistent, runtime.history, runtime.ta)), 1 << 20)

        for version in (5, 6):
            a, b = PineRuntime(source.format(version)), PineRuntime(source.format(version))
            bars = [Bar(i*60000, (i+1)*60000, 100., 111., 89., 99.+i%3, 15.) for i in range(60)]
            reference = [dump(a.step(bar, mode="realtime", confirmed=end), a)
                         for bar in bars for end in (False, False, True)]
            with native_scalar_experiment(self.native) as counts:
                observed = [dump(b.step(bar, mode="realtime", confirmed=end), b)
                            for bar in bars for end in (False, False, True)]
            self.assertEqual(reference, observed)
            self.assertGreater(counts["plans"], 0)
            self.assertGreater(counts["native_blocks"], 300)
            self.assertGreater(counts["uncompiled_shapes"], 0)

    def test_overflow_lexical_types_and_side_effects_remain_python(self):
        cases = (
            'x = 9223372036854775807\nplot(((x+1)-2)*3)',
            'x = true\nplot(((x+1)-2)*3)',
            'x = "str"\nplot(((x+1)-2)*3)',
        )
        bar = Bar(0, 60_000, 100, 102, 98, 100, 10)
        for expression in cases:
            source = '//@version=6\nindicator("Fallback")\n' + expression
            a, b = PineRuntime(source), PineRuntime(source)
            with self.assertRaises(PineError) as old:
                a.step(bar)
            with native_scalar_experiment(self.native):
                with self.assertRaises(PineError) as new:
                    b.step(bar)
            self.assertEqual(str(old.exception), str(new.exception))
            self.assertEqual(a.count, b.count, 0)

    def test_context_cleanup_and_no_reentrancy(self):
        with self.assertRaisesRegex(ValueError, "stop"):
            with native_scalar_experiment(self.native):
                with self.assertRaisesRegex(RuntimeError, "ALREADY_ACTIVE"):
                    with native_scalar_experiment(self.native):
                        self.fail("nested run")
                raise ValueError("stop")
        with native_scalar_experiment(self.native):
            pass

    def test_batched_slots_cast_and_fail_atomically_without_python_mutation(self):
        vm = self.native.make_plan(b"L\x00C\x00+\x00F\x01L\x01C\x01*\x00F\x02",
                                   ("a", "b", "c"), (2, 7))
        current = {"a": 3, "b": 999., "c": -18.}
        self.assertEqual(self.native.execute(vm, current), (5., 35.))
        self.assertEqual(current, {"a": 3, "b": 999., "c": -18.})
        self.assertIs(self.native.execute(vm, {"a": (1 << 53) + 7}), NotImplemented)
        invalid_type = self.native.make_plan(b"L\x00F\x01L\x01I\x02", ("a", "b", "c"), ())
        self.assertIs(self.native.execute(invalid_type, current), NotImplemented)
        self.assertEqual(current, {"a": 3, "b": 999., "c": -18.})
        for invalid in (
            b"L\x00F\x01",  # one store is not a batch
            b"L\x00F\x01L\x00F\x01",  # duplicate store
            b"L\x00F\x01L\x02",  # stack cannot escape a batch
            b"F\x01L\x00F\x02",  # first store underflows
        ):
            with self.assertRaisesRegex(ValueError, "bounded native scalar"):
                self.native.make_plan(invalid, ("a", "b", "c"), ())

    def test_batches_match_expression_vm_v5_v6_and_charge_identical_statements(self):
        source = """//@version={}
indicator("Typed pipeline")
float a = (close-open)*2+(high-low)
int n = (bar_index%7)*6-3
float b = (a*1.25 + n*2) - (close-open)
float missing = n == -3 ? na : close
float c = ((missing-low)*2 + b*3)-a
float d = (c*0.25 + (a - open)*0.4) + 0.0
plot(d)
plot(n[1])
plot(ta.cum(b))
"""
        bars = tuple(Bar(i*60000, (i+1)*60000, 100., 110., 90., 95.+i%8, 25.)
                     for i in range(45))
        for version in (5, 6):
            def run(use_batches):
                runtime = PineRuntime(source.format(version))
                runtime.measure_operations = True
                steps = []
                with native_scalar_experiment(self.native, use_batches=use_batches) as counts:
                    for bar in bars:
                        for confirmed in (False, False, True):
                            tick = runtime.step(bar, mode="realtime", confirmed=confirmed)
                            steps.append((encode_binary(encode_graph(
                                (tick, runtime.history, runtime.ta, runtime.persistent)), 1 << 20),
                                runtime.last_operation_counts["statements_charged"]))
                return steps, counts
            a, ac = run(False)
            b, bc = run(True)
            self.assertEqual(a, b)
            self.assertEqual(ac["native_batches"], 0)
            self.assertGreater(bc["native_batches"], 0)
            self.assertGreater(bc["native_statements"], 200)
            self.assertLess(bc["native_blocks"], ac["native_blocks"])
            self.assertEqual(bc["batch_fallbacks"], 0)

    def test_batch_overflow_and_budgets_preserve_python_error_tokens(self):
        cases = (
            'int a = (bar_index + 1)*2 - 1\nint b = (a*9223372036854775807 + 1)*3',
            'for j=0 to 498\n    k=j\nfloat a = (close-open)*2 + high\nfloat b = a*3 + low',
            'float a = (close-open)*2 + high\nint b = a*3 + low',
        )
        bar = Bar(0, 60_000, 100, 102, 98, 100, 10)
        for body in cases:
            errors = []
            for use_batches in (False, True):
                runtime = PineRuntime('//@version=6\nindicator("Rollback")\n'+body, statement_budget=1000)
                with native_scalar_experiment(self.native, use_batches=use_batches) as counts:
                    with self.assertRaises(PineError) as info:
                        runtime.step(bar)
                    errors.append(str(info.exception))
                self.assertEqual(runtime.count, 0)
                self.assertEqual(runtime.history, {})
                if use_batches:
                    self.assertEqual(counts["native_batches"], 0)
                    self.assertEqual(counts["batch_fallbacks"], 1)
            self.assertEqual(errors[0], errors[1])

    def test_forward_edges_join_and_do_not_load_the_dead_branch(self):
        #     condition ? good : deliberately unavailable
        names = ("test", "good", "absent")
        ops = b"L\x00?\x04L\x01J\x05L\x02"
        plan = self.native.make_plan(ops, names, ())
        self.assertEqual(self.native.execute(plan, {"test": True, "good": 37}), 37)
        self.assertIs(self.native.execute(plan, {"test": False, "good": 37}), NotImplemented)
        self.assertIs(self.native.execute(plan, {"test": 1, "good": 37}), NotImplemented)
        numeric = self.native.make_plan(ops.replace(b"?", b"~"), names, ())
        self.assertEqual(self.native.execute(numeric, {"test": -23, "good": 37}), 37)
        self.assertEqual(self.native.execute(numeric, {"test": None, "absent": 9}), 9)
        for malformed in (
            ops[:2] + b"?\x00" + ops[4:],             # backward edge
            ops[:2] + b"?\x06" + ops[4:],             # past end
            ops[:8] + b"L\x02L\x01",                 # mismatched join
            b"L\x00?\x04L\x01I\x01L\x02I\x02",  # skips a store
            b"L\x00?\x03L\x01L\x02",              # mismatched depth
        ):
            with self.assertRaisesRegex(ValueError, "bounded native scalar"):
                self.native.make_plan(malformed, names, ())

    def test_native_control_flow_matches_both_versions_and_reference(self):
        source = """//@version={}
indicator("Guarded flow")
int n = bar_index % 5
float a = n < 2 ? (close-open)*2 + low : (close+open)*2 + high
float b = n == 1 ? ((a-high)*3 - low) : n >= 4 ? na : (a-low)*5 + close
float c = (b + close)*2 - open
plot(c)
float d = close > open ? c + close - low : c * 3 + open
float e = (d + a)*2 + high
plot(e)
plot(c[1])
plot(ta.cum(b))
"""
        bars = tuple(Bar(i*60000, (i+1)*60000, 100., 111., 89., 96.+i % 9, 25.)
                     for i in range(50))
        for version in (5, 6):
            def run(use_flow):
                runtime = PineRuntime(source.format(version))
                runtime.measure_operations = True
                steps = []
                with native_scalar_experiment(self.native, use_batches=True,
                                              use_control_flow=use_flow) as counts:
                    for bar in bars:
                        for confirmed in (False, False, True):
                            tick = runtime.step(bar, mode="realtime", confirmed=confirmed)
                            steps.append((encode_binary(encode_graph(
                                (tick, runtime.history, runtime.ta, runtime.persistent)),
                                1 << 20), runtime.last_operation_counts["statements_charged"]))
                return steps, counts
            before, left = run(False)
            after, right = run(True)
            self.assertEqual(before, after)
            self.assertGreater(right["native_statements"], left["native_statements"])
            self.assertEqual(right["native_control_flow_batches"], len(bars) * 3)
            self.assertGreater(right["batch_fallbacks"], 0)  # float comparison stays Python

    def test_control_flow_deopts_rollback_for_a_selected_overflow_only(self):
        source = """//@version={}
indicator("Either safe or error")
int n = bar_index % 2
int a = n == 0 ? (bar_index*2 + 3)-1 : (n+9223372036854775807)*2
float b = (a+low)*3-close
plot(b)
"""
        for version in (5, 6):
            failures = []
            for native in (False, True):
                runtime = PineRuntime(source.format(version))
                with native_scalar_experiment(self.native, use_batches=True,
                                              use_control_flow=native) as counts:
                    runtime.step(Bar(0, 60000, 5., 7., 3., 5., 1.))
                    with self.assertRaises(PineError) as info:
                        runtime.step(Bar(60000, 120000, 6., 7., 3., 6., 1.))
                    failures.append(str(info.exception))
                self.assertEqual(runtime.count, 1)
                if native:
                    self.assertEqual(counts["native_batches"], 1)
                    self.assertEqual(counts["batch_fallbacks"], 1)
            self.assertEqual(failures[0], failures[1])

    def test_local_batches_preserve_loop_scopes_and_realtime_history(self):
        source = """//@version={}
indicator("Native lexical loop")
int spread = 2
var float signal = 0
for j=0 to 5
    float spread = (high-low)*2 + j
    float residual = j < 2 ? spread-close+open : spread*2-open
    float output = (residual+spread)*2 - j
    signal := signal + output
plot(signal)
plot(spread)
plot(signal[1])
"""
        bars = tuple(Bar(i*60000, (i+1)*60000, 100., 110., 90., 95. + i % 8, 25.)
                     for i in range(16))
        for version in (5, 6):
            def run(enable_local):
                runtime = PineRuntime(source.format(version))
                runtime.measure_operations = True
                with native_scalar_experiment(self.native, use_batches=True, use_control_flow=True,
                                              use_local_batches=enable_local) as counts:
                    steps = []
                    for candle in bars:
                        for confirmed in (False, False, True):
                            result = runtime.step(candle, mode="realtime", confirmed=confirmed)
                            steps.append((encode_binary(encode_graph(
                                (result, runtime.history, runtime.ta, runtime.persistent)), 1 << 20),
                                runtime.last_operation_counts["statements_charged"]))
                return steps, counts
            baseline, old = run(False)
            candidate, new = run(True)
            self.assertEqual(candidate, baseline)
            self.assertEqual(old["native_batches"], 0)
            self.assertEqual(new["native_local_batches"], 16 * 3 * 6)
            self.assertEqual(new["native_statements"], 16 * 3 * 6 * 3)
            self.assertEqual(new["batch_fallbacks"], 0)

    def test_local_batches_keep_reference_budget_error_and_rollback(self):
        source = """//@version=6
indicator("Native local fallback")
var float signal = 0
for j=0 to 900
    float a = (high-low)*2 + j
    float b = (a-open)*2 + close
    signal := signal + b
plot(signal)
"""
        errors = []
        for enable_local in (False, True):
            runtime = PineRuntime(source, statement_budget=1000)
            with native_scalar_experiment(self.native, use_batches=True, use_control_flow=True,
                                          use_local_batches=enable_local) as counts:
                with self.assertRaises(PineError) as err:
                    runtime.step(Bar(0, 60000, 100., 110., 90., 95., 25.))
            errors.append(str(err.exception))
            self.assertEqual(runtime.count, 0)
            self.assertEqual(runtime.persistent, {})
            self.assertEqual(runtime.history, {})
        self.assertEqual(errors[0], errors[1])

    def test_scoped_v6_boolean_ops_keep_lazy_python_semantics(self):
        source = """//@version=6
indicator("Native local logic")
var float signal = 0
for j=0 to 2
    float a = (j < 1 and not (j == 0)) ? j + high : (j + 1) * 2.0
    float b = (j == 0 or j == 1) ? (a + close) * 2 : 0.0
    signal := a + b
plot(signal)
"""
        bar = Bar(0, 60000, 100., 110., 90., 95., 25.)
        a, b = PineRuntime(source), PineRuntime(source)
        expected = a.step(bar)
        with native_scalar_experiment(self.native, use_batches=True, use_control_flow=True,
                                      use_local_batches=True) as counts:
            got = b.step(bar)
        self.assertEqual(got, expected)
        self.assertEqual(counts["native_local_batches"], 3)
        self.assertEqual(counts["batch_fallbacks"], 0)

    def test_boolean_bytecode_only_accepts_boolean_and_does_not_read_dead_arm(self):
        code = b"L\x00?\x05L\x01B\x00J\x06C\x00"
        plan = self.native.make_plan(code, ("p", "q"), (False,))
        for source, expected in (({"p": False}, False), ({"p": True, "q": True}, True),
                                 ({"p": True, "q": 1}, NotImplemented),
                                 ({"p": True}, NotImplemented), ({"p": None}, NotImplemented)):
            self.assertIs(self.native.execute(plan, source), expected)
        for code in (b"B\x00", b"L\x00!\x01"):
            with self.assertRaisesRegex(ValueError, "bounded native scalar"):
                self.native.make_plan(code, ("p",), ())

    def test_v5_certified_integer_division_direct_edge_guards(self):
        plan = self.native.make_plan(b"L\x00L\x01D\x00", ("lhs", "rhs"), ())
        for x, y, wanted in ((7, 4, 1), (-7, 4, -1), (7, -4, -1), (-7, -4, 1),
                             (7, 0, None), (None, 4, None), (7, 4., 1.75),
                             (-(1 << 63), 3, -3074457345618258602)):
            self.same(self.native.execute(plan, {"lhs": x, "rhs": y}), wanted)
        for x, y in ((-(1 << 63), -1), ((1 << 53) + 1, 2.), (True, 2)):
            self.assertIs(self.native.execute(plan, {"lhs": x, "rhs": y}), NotImplemented)
        with self.assertRaisesRegex(ValueError, "bounded native scalar"):
            self.native.make_plan(b"L\x00L\x01D\x01", ("lhs", "rhs"), ())

    def test_v5_certified_division_matches_native_and_python_at_same_sites(self):
        source = """//@version=5
indicator("Certificate witness")
const int fixed = 7
int modulo = bar_index % 8
float truncation = (-fixed/4) * 2 + 1
float fractional = (modulo/4) * 2 + 1
float mixed = (fixed/4.0) * 2 + 1
float zero = (fixed/0)*2 + 1
var float score = 0
for j=0 to 3
    int fixed = j + 5
    float scoped = (fixed/4) * 2 + 1
    float result = (scoped-truncation)*2 + high - close
    score += result
plot(score)
plot(truncation)
plot(fractional)
plot(mixed)
plot(zero)
"""
        bars = tuple(Bar(i*60000, (i+1)*60000, 100., 110., 90., 95. + i % 8, 25.)
                     for i in range(16))

        def run(proposed):
            runtime = PineRuntime(source)
            self.assertEqual(len(runtime.program.v5_constant_divisions), 3)
            runtime.measure_operations = True
            with native_scalar_experiment(self.native, use_batches=True, use_control_flow=True,
                                          use_local_batches=True, use_v5_division=proposed) as counts:
                rows = []
                for bar in bars:
                    for confirmed in (False, False, True):
                        result = runtime.step(bar, mode="realtime", confirmed=confirmed)
                        rows.append((encode_binary(encode_graph(
                            (result, runtime.persistent, runtime.history, runtime.local_history)),
                            1 << 20), runtime.last_operation_counts["statements_charged"]))
            return rows, counts
        old, oc = run(False)
        new, nc = run(True)
        self.assertEqual(old, new)
        self.assertEqual(oc["native_batches"], 0)
        self.assertEqual(nc["native_local_batches"], 192)
        self.assertGreater(nc["native_batches"], nc["native_local_batches"])
        self.assertEqual(nc["batch_fallbacks"], 0)
