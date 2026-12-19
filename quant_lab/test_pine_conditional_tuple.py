"""Block-returned tuples stay lazy, typed, scoped, and causal."""
import unittest

from pine_frontend import PineError, compile_pine
from pine_replay_checkpoint import capture, restore
from pine_runtime import Bar, PineRuntime

M=60_000


def source(v, body):
    return f'//@version={v}\nindicator("Branch tuple")\n' + body


def bar(i, price=10):
    return Bar(i*M,(i+1)*M,price,price,price,price,1)


def vals(out):
    return tuple(value for _,value in out.plots)


BODY = """var int hits = 0
float hidden = 555.0
[price, sequence] = if bar_index == 0
    hits += 1
    [float(na), int(na)]
else if bar_index == 1
    float hidden = close + 2.0
    hits += 10
    [hidden, bar_index]
else
    switch bar_index
        2 =>
            hits += 100
            [close + 3.0, bar_index]
        =>
            hits += 1000
            [close + 5.0, bar_index]
[later, timeIndex] = switch bar_index
    0 => [float(na), int(na)]
    1 =>
        if close > 0
            [price - 1.0, sequence]
        else
            runtime.error("never selected")
            [1.0, 0]
    => [price,sequence]
alias = later
lag = timeIndex[1]
plot(alias)
plot(lag)
plot(hits)
plot(hidden)
"""


class ConditionalTupleTests(unittest.TestCase):
    def test_nested_if_switch_select_only_one_scope_and_preserve_missing_types(self):
        expected=((None,None,1,555),(12,None,11,555),(15,1,111,555),(18,2,1111,555))
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    vm=PineRuntime(source(version,BODY))
                    for i, row in enumerate(expected):
                        self.assertEqual(vals(vm.step(bar(i,10+i),mode=mode)),row)
                    self.assertEqual((vm.types["alias"],vm.types["lag"]),("float","int"))
                    self.assertEqual(vm.persistent["hits"],1111)

    def test_replay_codec_roundtrip_preserves_branch_and_history(self):
        code=source(6,BODY)
        def step(vm,i):
            vm.chart_meta["chart.right_visible_bar_time"]=i*M
            return vm.step(bar(i,10+i),mode="replay")
        original=PineRuntime(code)
        first=step(original,0)
        packed=capture(1,(("if-switch",original),),(("if-switch",first,None),))
        fresh=PineRuntime(code)
        restore(packed,1,(("if-switch",fresh),),bar(0))
        for i in (1,2,3):
            self.assertEqual(step(original,i),step(fresh,i))
        self.assertEqual(original.persistent,fresh.persistent)

    def test_unselected_invalid_shape_is_rejected_before_runtime(self):
        for body, why in (
            ("[a,b] = if true\n    [1,2]\n","explicit else/default"),
            ("[a,b] = switch 1\n    1 => [2,3]\n","explicit else/default"),
            ("[a,b] = if true\n    [1,2]\nelse\n    [3,4,5]\n","arity"),
            ("[a,b] = switch 1\n    1 => [2,3]\n    => 6\n","explicit tuple"),
            ("[a,b] = if true\n    [1,2]\nelse if false\n    [2,3]\n","explicit else/default"),
            ("[a,b] = switch 1\n    1 => [2,3]\n    =>\n        plot(close)\n        [5,6]\n","plot"),
        ):
            with self.subTest(why=why):
                with self.assertRaisesRegex(PineError,why):
                    compile_pine(source(6,body))
