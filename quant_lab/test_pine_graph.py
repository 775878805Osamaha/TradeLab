from copy import deepcopy
from dataclasses import dataclass
import unittest

from pine_collections import PineArray, dispatch_array
from pine_graph import PineObject


@dataclass(eq=False)
class LegacyObject:
    kind: str
    fields: dict


def graph(cls):
    root = cls("Root", {"score": 4.25})
    child = cls("Child", {"root": root, "enabled": True, "text": "pine", "missing": None})
    self_link = cls("Child", {})
    items = PineArray("Child", (child, child, self_link), lambda v: getattr(v, "kind", None))
    root.fields.update(items=items, child=child, alias=child)
    self_link.fields.update(myself=self_link, owner=root)
    return {"root": root, "child": child, "array": items, "fields": child.fields}


def receipt(bank):
    root, child, items = (bank[k] for k in ("root", "child", "array"))
    return (
        root.kind, root.fields["score"], items.values[0].fields["text"], len(items),
        root.fields["items"] is items, root.fields["child"] is child, root.fields["alias"] is child,
        child.fields["root"] is root, items.values[0] is items.values[1] is child,
        child.fields is bank["fields"], items[-1].fields["myself"] is items[-1],
        items[-1].fields["owner"] is root,
    )


class ObjectSnapshotTests(unittest.TestCase):
    def test_legacy_differential_cycles_and_overlapping_roots(self):
        expected = deepcopy(graph(LegacyObject))
        source = graph(PineObject)
        actual = deepcopy(source)
        self.assertEqual(receipt(expected), receipt(actual))
        self.assertTrue(all(receipt(actual)[4:]))
        self.assertIsNot(source["root"], actual["root"])
        self.assertIsNot(source["fields"], actual["fields"])
        shallow = PineObject(actual["root"].kind, dict(actual["root"].fields))
        self.assertIs(shallow.fields["child"], actual["child"])

    def test_provisional_and_failed_snapshots_then_commit(self):
        committed = graph(PineObject)
        before = receipt(committed)
        for label in ("exception", "provisional"):
            candidate = deepcopy(committed)
            candidate["root"].fields["score"] += 1
            dispatch_array("push", candidate["array"], candidate["array"][-1])
            dispatch_array("remove", candidate["array"], 0)
            candidate["child"].fields["text"] = label
            self.assertEqual(receipt(committed), before)
        closing = deepcopy(committed)
        closing["child"].fields["text"] = "close"
        committed = closing
        next_tick = deepcopy(committed)
        self.assertEqual(next_tick["root"].fields["child"].fields["text"], "close")
        self.assertTrue(all(receipt(next_tick)[4:]))

    def test_external_state_and_slots(self):
        class Extended(PineObject):
            __slots__ = ("extra",)
        node = Extended("Extended", {})
        node.extra = [node, node.fields]
        node.attributes = {"state": node.__dict__}
        out = deepcopy(node)
        self.assertIs(out.extra[0], out)
        self.assertIs(out.extra[1], out.fields)
        self.assertIs(out.attributes["state"], out.__dict__)

    def test_field_dict_alias_and_backedge(self):
        node = PineObject("Node", {})
        node.fields["attributes"] = node.__dict__
        node.fields["itself"] = node.fields
        clone = deepcopy([node.fields, node, node.__dict__])
        self.assertIs(clone[0], clone[1].fields)
        self.assertIs(clone[0], clone[0]["itself"])
        self.assertIs(clone[2], clone[0]["attributes"])
        self.assertIs(clone[2], clone[1].__dict__)

    def test_engine_differential_failed_tick_rollback_and_close_commit(self):
        import pine_runtime
        from pine_frontend import PineError
        from unittest.mock import patch

        script = """//@version=6
indicator("alias transaction")
type Item
    float score
type Outer
    array<Item> items
var Item item = Item.new(0)
var Outer outer = Outer.new(array.new<Item>(2, item))
Item alias = outer.items.get(0)
alias.score += close
varip int ticks = 0
ticks += 1
if close == 9
    outer.items.get(50)
plot(item.score, "root")
plot(outer.items.get(1).score, "alias")
plot(ticks, "ticks")
"""

        def trace(cls):
            with patch.object(pine_runtime, "PineObject", cls):
                engine = pine_runtime.PineRuntime(script)

                def step(i, close, volume, confirmed):
                    bar = pine_runtime.Bar(i*60000, (i+1)*60000, 10, 12, 8, close, volume)
                    return engine.step(bar, mode="realtime", confirmed=confirmed).plots

                rows = [step(0,10,10,True), step(1,10,10,False)]
                with self.assertRaisesRegex(PineError, "outside size"):
                    step(1,9,11,False)
                rows.extend((step(1,11,12,False), step(1,12,13,True), step(2,10,10,True)))
                return [[v for _,v in row] for row in rows]

        self.assertEqual(trace(LegacyObject), trace(PineObject))
        self.assertEqual(trace(PineObject),
                         [[10,10,1],[20,20,2],[21,21,3],[22,22,4],[32,32,5]])
