"""Arity-known UDF tuple arms preserve typed missing parameters."""
import unittest

from pine_frontend import PineError, compile_pine
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

M=60_000


def src(v, body):
    return f'//@version={v}\nindicator("Conditional UDF tuples")\n'+body


def bar(i, close):
    return Bar(i*M,(i+1)*M,close,close,close,close,1)


def plots(out):
    return tuple(v for _,v in out.plots)


BODY="""float value = 888.0
missingOrValue(float value, int at=0) => [value, at]
pair(float x, int t) =>
    result = x + 0.5
    [result,t]
[p,t] = if bar_index == 0
    missingOrValue(at=int(na), value=float(na))
else
    pair(close, bar_index)
[z,s] = switch bar_index
    0 => pair(float(na), int(na))
    1 => missingOrValue(p, t)
    => [p,t]
first = z
prior = s[1]
plot(first)
plot(prior)
plot(value)
"""


class ConditionalUDFTupleTests(unittest.TestCase):
    def test_v5_v6_arm_arity_and_typed_parameter_do_not_leak_scope(self):
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    vm=PineRuntime(src(version,BODY))
                    expected=((None,None,888),(11.5,None,888),(12.5,1,888))
                    for i,row in enumerate(expected):
                        self.assertEqual(plots(vm.step(bar(i,10+i),mode=mode)),row)
                    self.assertEqual((vm.types["p"],vm.types["t"],vm.types["first"],vm.types["prior"]),
                                     ("float","int","float","int"))
                    self.assertNotIn("x",vm.types)

    def test_replay_codec_admits_typed_na_branch_without_advancing_history(self):
        code=src(6,BODY)
        original=PineRuntime(code)
        original.chart_meta["chart.right_visible_bar_time"]=0
        first=original.step(bar(0,10),mode="replay")
        self.assertEqual(plots(first),(None,None,888))
        packed=capture(1,(("branches",original),),(("branches",first,None),))
        renewed=PineRuntime(code)
        restore(packed,1,(("branches",renewed),),bar(0,10))
        for i in (1,2,3):
            self.assertEqual(
                original.step(bar(i,10+i),mode="replay"),
                renewed.step(bar(i,10+i),mode="replay"),
            )

    def test_unselected_udf_is_not_invoked(self):
        vm=PineRuntime(src(6,"""explode(float x) =>
    runtime.error("forbidden branch")
    [x,0]
[a,b] = switch bar_index
    9 => explode(close)
    => [close,bar_index]
plot(a)
plot(b)
"""))
        for i in range(3):
            self.assertEqual(plots(vm.step(bar(i,10+i))),(10+i,i))

    def test_rejects_mismatched_opaque_and_overloaded_arms_before_evaluation(self):
        conditional="""[a,b] = if true
    [close,bar_index]
else
    pair(close)
"""
        cases=(
            ("pair(float x) => [x,1,2]\n"+conditional,"arity does not match"),
            ("pair(float x) => x\n"+conditional,"arity-known"),
            ("pair(float x) => [x,1]\n"+conditional+"pair(int x) => [x,1]\n","non-overloaded"),
        )
        for code,why in cases:
            with self.subTest(why=why),self.assertRaisesRegex(PineError,why):
                compile_pine(src(6,code))
