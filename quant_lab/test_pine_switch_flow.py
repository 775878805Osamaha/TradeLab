"""Statement switch routes lexical loop transfer without losing arm scope."""
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import Bar, PineRuntime


def program(version, body):
    return f'//@version={version}\nindicator("switch flow")\n' + body


def candle(i, price=10):
    time = 60_000*i
    return Bar(time,time+60_000,price,price,price,price,1)


def vals(result):
    return tuple(v for _,v in result.plots)


class PineSwitchFlow(unittest.TestCase):
    def test_nearest_loop_transfer_and_inline_field_update(self):
        body = """type Totals
    int sum = 0
Totals state = Totals.new()
int completions = 0
for outer = 1 to 2
    for inner = 0 to 5
        switch inner
            1 => continue
            3 =>
                if outer >= 1
                    break
            => state.sum += 10*outer+inner
        completions += 1
    completions += 10
plot(state.sum)
plot(completions)
"""
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    vm=PineRuntime(program(version,body))
                    for i in range(3):
                        self.assertEqual(vals(vm.step(candle(i),mode=mode)),(64,24))

    def test_collection_while_and_value_return(self):
        body = """int sum = 0
int seen = 0
for item in array.from(8,0,7,99,500)
    switch
        item == 0 =>
            continue
        item == 99 => break
        => sum += item
    seen += 1
int cur = 0
while cur < 5
    cur += 1
    switch cur
        2 => continue
        4 => break
        => sum += cur
    seen += 10
choose(bool enabled) =>
    switch enabled
        true => 11
        => 22
int chosen = switch
    sum > 0 => choose(bar_index == 0)
    => 33
plot(sum)
plot(seen)
plot(cur)
plot(chosen)
"""
        for version in (5,6):
            vm=PineRuntime(program(version,body))
            self.assertEqual(vals(vm.step(candle(0))),(19,22,4,11))
            self.assertEqual(vals(vm.step(candle(1))),(19,22,4,22))

    def test_outside_loop_and_assigned_switch_keep_fail_closed_diagnostics(self):
        for version in (5,6):
            for word in ("break","continue"):
                source=program(version,f"switch\n    true => {word}\n")
                with self.assertRaisesRegex(PineError,fr"{word} outside loop"):
                    compile_pine(source)
            value=program(version,"""for i = 0 to 2
    int result = switch
        true => break
        => 22
""")
            vm=PineRuntime(value)
            with self.assertRaisesRegex(PineError,"cannot produce an assigned switch value"):
                vm.step(candle(0))
            self.assertEqual(vm.count,0)

    def test_failed_arm_does_not_publish_and_same_bar_can_retry(self):
        source=program(6,"""var int total = 0
for i = 0 to 3
    switch i
        0 => total += 10
        1 =>
            if close < 10
                runtime.error("bad revision")
            continue
        2 => break
        => total += 400
plot(total)
""")
        vm=PineRuntime(source)
        self.assertEqual(vals(vm.step(candle(0))),(10,))
        with self.assertRaisesRegex(PineError,"bad revision"):
            vm.step(candle(1,9))
        self.assertEqual(vm.count,1)
        self.assertEqual(vm.persistent["total"],10)
        self.assertEqual(vals(vm.step(candle(1))),(20,))
