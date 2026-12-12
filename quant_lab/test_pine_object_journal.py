from copy import deepcopy
import gc
import unittest
import weakref

from pine_collections import PineArray, dispatch_array
from pine_frontend import PineError
from pine_graph import PineObject, object_ids
from pine_object_journal import ObjectMutationJournal
from pine_runtime import Bar, PineRuntime
from pine_tabular_collections import PineMap, PineMatrix, dispatch_map, dispatch_matrix


class MutationJournalTest(unittest.TestCase):
    def test_shallow_images_preserve_cycles_aliases_and_order(self):
        node = PineObject("Node", {})
        items = PineArray("Node", (node, node), lambda obj: obj.kind)
        mapping = PineMap("int", "Node", lambda obj: obj.kind)
        dispatch_map("put", mapping, 1, node)
        dispatch_map("put", mapping, 2, node)
        matrix = PineMatrix("int", 2, 2, 4)
        node.fields.update(node=node, items=items, mapping=mapping, matrix=matrix)
        journal = ObjectMutationJournal(object_ids([node]))
        journal.record_fields(node)
        node.fields["node"] = None
        journal.record_collection(items, "shift")
        dispatch_array("shift", items)
        journal.record_collection(items, "clear")
        dispatch_array("clear", items)
        journal.record_collection(mapping, "remove")
        dispatch_map("remove", mapping, 1)
        dispatch_map("put", mapping, 1, node)
        journal.record_collection(matrix, "set")
        dispatch_matrix("set", matrix, 0, 0, 42)
        self.assertEqual(len(journal), 4)
        journal.rollback()
        self.assertIs(node.fields["node"], node)
        self.assertIs(node.fields["items"], items)
        self.assertIs(items[0], items[1])
        self.assertIs(items[0], node)
        self.assertEqual(mapping.entries, ((1,node),(2,node)))
        self.assertEqual(dispatch_matrix("get", matrix, 0, 0), 4)
        self.assertEqual(len(journal), 0)

    def test_reuses_only_exact_reachable_topology(self):
        source = """//@version=6
indicator("topology")
type Node
    float score
var Node a = Node.new(0)
var array<Node> aa = array.new<Node>(2, a)
a.score += close
if close > 10
    aa.set(0, Node.new(close))
plot(aa.get(0).score, "node")
"""
        vm = PineRuntime(source, object_mutation_journal=True)
        vm.measure_operations = True
        for i, (price, reused, value, references) in enumerate((
            (10, False, 10, 2), (10, True, 20, 2),
            (11, False, 11, 3), (10, True, 11, 3),
        )):
            out = vm.step(Bar(i*60000, (i+1)*60000, 10, 11, 9, price, 0))
            self.assertEqual(out.plots, (("node", value),))
            stats = vm.last_operation_counts
            self.assertEqual(stats["journal_reused_graph_validation"], reused)
            self.assertEqual(stats["persistent_graph_references"], references)
        duplicate = deepcopy(vm)
        self.assertIsNot(duplicate.persistent["aa"], vm.persistent["aa"])
        tick = Bar(4*60000, 5*60000, 10, 11, 9, 10, 0)
        duplicate.step(tick, mode="realtime", confirmed=False)
        self.assertEqual(duplicate.persistent["a"].fields["score"], 41)
        self.assertEqual(vm.persistent["a"].fields["score"], 41)
        duplicate.step(tick, mode="realtime", confirmed=True)
        self.assertEqual(duplicate.persistent["a"].fields["score"], 51)
        self.assertEqual(vm.persistent["a"].fields["score"], 41)

    def test_commit_does_not_keep_obsolete_graph_ids_or_preimages_until_gc(self):
        source = """//@version=6
indicator("journal lifetime")
type Node
    float score
var array<Node> nodes = array.new<Node>(1, Node.new(0))
if bar_index > 0
    nodes.set(0, Node.new(close))
plot(nodes.get(0).score)
"""
        vm = PineRuntime(source, object_mutation_journal=True)
        enabled = gc.isenabled()
        gc.disable()
        try:
            vm.step(Bar(0, 60000, 10, 10, 10, 10, 0))
            prior = weakref.ref(vm._committed_reference_ids)
            old_node = weakref.ref(vm.persistent["nodes"][0])
            output = vm.step(Bar(60000, 120000, 11, 11, 11, 11, 0))
            self.assertEqual(output.plots, (("Plot", 11),))
            self.assertIsNone(prior())
            self.assertIsNone(old_node())
        finally:
            if enabled:
                gc.enable()

    def test_chart_point_mutation_has_the_same_rollback_boundary(self):
        source = """//@version=6
indicator("point rollback")
var chart.point point=chart.point.new(time, bar_index, 0)
point.price += close
plot(point.price)
"""
        for flag in (False, True):
            vm = PineRuntime(source, object_mutation_journal=flag)
            first=Bar(0, 60000, 10, 10, 10, 10, 0)
            second=Bar(60000, 120000, 12, 12, 12, 12, 0)
            self.assertEqual(vm.step(first).plots, (("Plot",10),))
            out=vm.step(second,mode="realtime",confirmed=False)
            self.assertEqual(out.plots, (("Plot",22),))
            self.assertEqual(vm.persistent["point"].price, 10)
            out=vm.step(second,mode="realtime",confirmed=True)
            self.assertEqual(out.plots, (("Plot",22),))

    def test_runtime_matches_copy_on_provisional_failed_and_confirmed_updates(self):
        source = """//@version=6
indicator("transaction")
type Node
    float sum
var Node a = Node.new(0)
var array<Node> aa = array.new<Node>(2, a)
var map<int,int> mm = map.new<int,int>()
var matrix<int> qq = matrix.new<int>(2, 2, 0)
varip array<int> ip = array.new<int>()
Node alias = aa.get(0)
alias.sum += close
array.push(aa, alias)
mm.put(mm.size(), aa.size())
map.put(mm, mm.size(), aa.size() + 1)
qq.set(0, 0, qq.get(0, 0) + 1)
matrix.set(qq, 1, 1, qq.get(1, 1) + 1)
array.push(ip, 1)
if close == 11
    aa.get(99)
plot(a.sum, "sum")
plot(aa.get(1).sum, "alias")
plot(aa.size(), "size")
plot(mm.size(), "map")
plot(qq.get(0, 0) + qq.get(1, 1), "matrix")
plot(ip.size(), "intrabar")
"""
        ticks = [(0,10,True),(1,9,False),(1,11,False),(1,12,False),(1,13,True),(2,10,True)]
        receipts = []
        for enabled in (False, True):
            vm=PineRuntime(source, object_mutation_journal=enabled)
            outgoing = []
            for i, close, confirmed in ticks:
                bar=Bar(i*60000, (i+1)*60000, 9, 14, 8, close, 10)
                if close == 11:
                    with self.assertRaisesRegex(PineError, "outside size"):
                        vm.step(bar, mode="realtime", confirmed=confirmed)
                    continue
                out=vm.step(bar, mode="realtime", confirmed=confirmed)
                outgoing.append(tuple(value for _, value in out.plots))
            receipts.append(outgoing)
        self.assertEqual(receipts[0], receipts[1])
        self.assertEqual(receipts[1], [
            (10,10,3,2,2,1),(19,19,4,4,4,2),(22,22,4,4,4,3),
            (23,23,4,4,4,4),(33,33,5,6,6,5)])
