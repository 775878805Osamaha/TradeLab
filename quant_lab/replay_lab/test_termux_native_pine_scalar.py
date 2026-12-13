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
