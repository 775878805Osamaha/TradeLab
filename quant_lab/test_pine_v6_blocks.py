from pathlib import Path
import unittest

from pine_frontend import PineError, compile_pine
from pine_runtime import PineRuntime
from test_pine_runtime import bar, script


def run(body):
    return PineRuntime(script(body))


class BlocksAndSeriesTests(unittest.TestCase):
    def test_checked_in_base_conformance_probe(self):
        path = Path(__file__).parent / "pine/conformance/pine_conformance_core.pine"
        src = path.read_text(encoding="utf-8")
        historical, replay = PineRuntime(src), PineRuntime(src)
        for i in range(12):
            a = historical.step(bar(i))
            b = replay.step(bar(i),mode="replay")
            count = min(8,i+1)
            self.assertEqual(a,b)
            self.assertEqual([v for _,v in a.plots], [i+1,i if i else None,1,count,3,count*3])

    def test_parenthesized_multiline_and_nested_else(self):
        e = run('''float score = (open +
  close) / 2
if close > open
    if close > 11
        score += 3
    else
        float bump = 1
        score += bump
else
    score -= 2
plot(score)
''')
        self.assertEqual([e.step(bar(i, c)).plots[0][1] for i,c in enumerate((10,11,12))], [8,11.5,14])

    def test_for_continue_and_break_and_while(self):
        e = run('''int total = 0
for i = 8 to 2 by 2
    if i == 6
        continue
    if i == 2
        break
    total += i
int j = 0
while j < 3
    j += 1
    total += j
plot(total)
''')
        self.assertEqual(e.step(bar()).plots[0][1], 18)

    def test_v6_dynamic_to_bound(self):
        e = run('''int limit = 5
int result = 0
for i = 0 to limit
    result += 1
    limit -= 1
plot(result)
''')
        self.assertEqual(e.step(bar()).plots[0][1], 3)

    def test_block_local_binding_cannot_escape(self):
        for source in ("if true\n    local = 1\nplot(local)", "if true\n    simple int x = 1",
                       "if true\n    continue", "else\n    a=1",
                       "for i = 1 to 3\n    i += 1", "a = 1\nif true\n    a=2"):
            with self.subTest(source=source), self.assertRaises(PineError):
                compile_pine(script(source))

    def test_loop_budget_aborts_without_commit(self):
        e = run('''varip int state = 0
state += 1
if close < 10
    while true
        state += 1
plot(state)
''')
        with self.assertRaisesRegex(PineError,"statement budget"):
            e.step(bar(close=9), mode="realtime")
        self.assertEqual(e.step(bar(), mode="realtime").plots[0][1], 1)

    def test_dynamic_series_offsets(self):
        e = run('''k = bar_index > 1 ? 2 : 1
plot(close[k])
''')
        self.assertEqual([e.step(bar(i,c)).plots[0][1] for i,c in enumerate((10,11,12))], [None,10,10])
        with self.assertRaisesRegex(PineError, "offset"):
            run("n = bar_index - 1\nplot(close[n])").step(bar())


class ArrayAndTATests(unittest.TestCase):
    def test_array_for_in_and_indexed_pair(self):
        e = run("""a = array.from(4,5)
int total = 0
for v in a
    total += v
for [i,v] in a
    total += i*v
plot(total)
""")
        self.assertEqual(e.step(bar()).plots[0][1],14)
        with self.assertRaisesRegex(PineError,"resizing"):
            run("a = array.from(1)\nfor v in a\n    a.push(v)").step(bar())

    def test_array_alias_and_copy_and_named_constructor(self):
        e = run('''array<int> a = array.new<int>(
    initial_value = 4,
    size = 1)
b = a
c = b.copy()
a.set(0, 9)
array.push(b, 5)
plot(b.get(-1))
plot(c.get(0))
plot(a.get(0))
''')
        self.assertEqual([v for _,v in e.step(bar()).plots], [5,4,9])

    def test_udt_refs_copy_and_nested_collections(self):
        e = run("""type Node
    int id = 2
    array<int> children
    bool touched
var root = Node.new(children=array.new<int>(1,2))
alias = root
var stash = array.new<Node>(1,root)
copied = root.copy()
alias.id += 1
alias.children.push(9)
peer = stash.get(0)
plot(peer.id)
plot(copied.id)
plot(copied.children.size())
plot(root.touched ? 1 : 0)
""")
        self.assertEqual([v for _,v in e.step(bar()).plots], [3,2,2,0])
        self.assertEqual([v for _,v in e.step(bar(1)).plots], [4,3,3,0])

    def test_udt_restores_fields_and_alias_after_realtime_ticks(self):
        e = run("""type State
    int count = 0
var state=State.new()
var alias=state
alias.count += 1
plot(state.count)
""")
        self.assertEqual(e.step(bar(),mode="realtime",confirmed=False).plots[0][1],1)
        self.assertEqual(e.step(bar(volume=21),mode="realtime",confirmed=False).plots[0][1],1)
        self.assertEqual(e.step(bar(volume=22),mode="realtime").plots[0][1],1)
        self.assertEqual(e.step(bar(1)).plots[0][1],2)

    def test_fail_closed_unimplemented_field_persistence_and_bad_mutation(self):
        for source, reason in (
                ("type Node\n    varip int id\nn = Node.new()", "varip field persistence"),
                ("type Node\n    int id\nvarip n = Node.new()", "varip"),
                ("type Node\n    int id\nn = Node.new()\nn.id := false", "type int")):
            with self.subTest(source=source), self.assertRaisesRegex(PineError,reason):
                run(source).step(bar())

    def test_array_rollback_varip_and_failed_calls_atomic(self):
        e = run('''var a = array.new<int>()
varip b = array.new_int(0)
a.push(bar_index)
b.push(bar_index)
if close < 10
    b.set(99,0)
plot(a.size())
plot(b.size())
''')
        def tick(bar_, confirmed=False):
            return [v for _,v in e.step(bar_,mode="realtime",confirmed=confirmed).plots]
        self.assertEqual(tick(bar()),[1,1])
        with self.assertRaisesRegex(PineError,"outside size"):
            tick(bar(close=9))
        self.assertEqual(tick(bar(volume=21)),[1,2])
        self.assertEqual(tick(bar(volume=22),True),[1,3])
        self.assertEqual(tick(bar(1)),[2,4])

    def test_mixed_bank_alias_and_array_history_explicit_rejection(self):
        with self.assertRaisesRegex(PineError,"sharing"):
            run("var a = array.new<int>()\nvarip b = a\nplot(b.size())").step(bar())
        with self.assertRaisesRegex(PineError,"history of collection"):
            run("a = array.new<int>()\nplot(na(a[1]) ? 1 : 0)").step(bar())

    def test_ta_multicall_sites_and_realtime_recalculate_from_commit(self):
        e = run('''s = ta.sma(close, 2)
float f = ta.ema(close, 3)
plot(s)
plot(f)
plot(ta.atr(2))
plot(ta.highest(2))
''')
        self.assertEqual([v for _,v in e.step(bar()).plots],[None,10,None,None])
        self.assertEqual([v for _,v in e.step(bar(1,11),mode="realtime",confirmed=False).plots],
                         [10.5,10.5,4,12])
        self.assertEqual([v for _,v in e.step(bar(1,12),mode="realtime").plots],
                         [11,11,4,12])

    def test_ta_is_not_silently_evaluated_only_in_selected_bars(self):
        for code in ("x = bar_index == 0 ? ta.ema(close, 2) : 0",
                     "var float x = ta.ema(close, 2)",
                     "if true\n    float x = ta.ema(close, 2)"):
            with self.assertRaisesRegex(PineError,"every bar"):
                compile_pine(script(code))


if __name__ == "__main__":
    unittest.main()
