"""Graph-backed heap metrics are not process RSS or logical admission costs."""
from sys import getsizeof
import unittest

from pine_compact_fields import CompactFields
from pine_graph import DEFAULT_PERSISTENT_CELLS, PineObject
from pine_graph_receipt import describe_persistent_graph


class PhysicalGraphReceiptTests(unittest.TestCase):
    def test_shared_backing_dict_is_physically_charged_once_not_logically_merged(self):
        shared = {"ordinary_scalar": 1}
        left, right = PineObject("Generic", shared), PineObject("Generic", shared)
        result = describe_persistent_graph(dict(left=left, right=right),
                                           cell_budget=DEFAULT_PERSISTENT_CELLS)
        self.assertEqual((result["cells"], result["references"]), (2, 2))
        storage = result["unique_shallow_python_storage"]
        expected = {"node_wrappers": getsizeof(left) + getsizeof(right),
                    "instance_state": getsizeof(vars(left)) + getsizeof(vars(right)),
                    "backing_stores": getsizeof(shared)}
        self.assertEqual(storage, {"categories": expected, "total_bytes": sum(expected.values()),
                                   "includes_worker_rss": False})

    def test_compact_layout_hints_once_but_mutable_storage_and_records_remain_distinct(self):
        left_fields = CompactFields({"score": 1, "enabled": True}, scalar_names=("score", "enabled"))
        right_fields = CompactFields({"score": 2, "enabled": False}, scalar_names=("score", "enabled"))
        left, right = PineObject("Generic", left_fields), PineObject("Generic", right_fields)
        self.assertIs(left_fields._indices, right_fields._indices)
        self.assertIs(left_fields._graph_hint, right_fields._graph_hint)
        result = describe_persistent_graph(dict(a=left, b=right, alias=left),
                                           cell_budget=DEFAULT_PERSISTENT_CELLS)
        self.assertEqual((result["cells"], result["references"]), (4, 2))
        actual = result["unique_shallow_python_storage"]["categories"]
        self.assertEqual(actual["compact_shared_layouts"],
                         sum(map(getsizeof, (left_fields._indices, left_fields._graph_hint,
                                             left_fields._graph_hint[1]))))
        self.assertEqual(actual["compact_field_wrappers"], getsizeof(left_fields) + getsizeof(right_fields))
        self.assertEqual(actual["backing_stores"], getsizeof(left_fields._cells) + getsizeof(right_fields._cells))
        self.assertEqual(result["overlapping_cells"], 0)
