import copy
import unittest
from dataclasses import dataclass
from unittest.mock import patch

from pine_collections import PineArray, PineCollectionError, dispatch_array
from pine_tabular_collections import (
    MAP_METHODS, MATRIX_METHODS, PineMap, PineMatrix,
    construct_map, construct_matrix, dispatch_map, dispatch_matrix,
)


@dataclass
class Point:
    members: PineArray


def kind(value):
    return "Point" if isinstance(value, Point) else None


class PineMapTests(unittest.TestCase):
    def test_pine_get_put_remove_returns_and_insertion_order(self):
        m = construct_map("map.new", "string", "int")
        alias = m
        self.assertIsNone(dispatch_map("map.put", alias, "a", 1))
        dispatch_map("put", m, "b", 2)
        self.assertEqual(dispatch_map("put", m, "a", 8), 1)
        self.assertEqual(dispatch_map("keys", m).values, ("a", "b"))
        self.assertEqual(dispatch_map("values", m).values, (8, 2))
        self.assertEqual(dispatch_map("get", m, "a"), 8)
        self.assertIsNone(dispatch_map("get", m, "c"))
        self.assertFalse(dispatch_map("contains", m, "c"))
        self.assertEqual(dispatch_map("remove", m, "a"), 8)
        dispatch_map("put", m, "a", 1)
        self.assertEqual(m.entries, (("b", 2), ("a", 1)))
        dispatch_map("clear", m)
        self.assertEqual(dispatch_map("size", alias), 0)

    def test_typed_limits_and_atomic_put_all(self):
        m = PineMap("int", "float")
        n = PineMap("int", "float")
        dispatch_map("put", n, 1, 5)
        dispatch_map("put", n, 2, 7)
        dispatch_map("put", m, 3, 9)
        with patch("pine_tabular_collections.MAX_MAP_PAIRS", 2):
            with self.assertRaises(PineCollectionError):
                dispatch_map("put_all", m, n)
            self.assertEqual(m.entries, ((3, 9.0),))
            dispatch_map("put", m, 4, 3)
            self.assertEqual(dispatch_map("put", m, 4, 6), 3.)
            with self.assertRaises(PineCollectionError):
                dispatch_map("put", m, 5, 1)
        for key, value in ((True, 2), (None, 2), (7, True), (7, PineMatrix("int"))):
            with self.assertRaises(PineCollectionError):
                dispatch_map("put", m, key, value)
        with self.assertRaises(PineCollectionError):
            PineMap("Point", "int")
        with self.assertRaises(PineCollectionError):
            dispatch_map("put_all", m, PineMap("int", "string"))
        self.assertIn("put_all", MAP_METHODS)

    def test_opaque_reference_shallow_copy_and_array_snapshot(self):
        m = construct_map("new", "string", "Point", reference_type=kind)
        value = Point(PineArray("int", (1,)))
        dispatch_map("put", m, "a", value)
        clone = dispatch_map("copy", m)
        list_snapshot = dispatch_map("values", m)
        self.assertIsNot(m, clone)
        self.assertIs(dispatch_map("get", clone, "a"), value)
        dispatch_array("set", list_snapshot, 0, None)
        self.assertIs(dispatch_map("get", clone, "a"), value)
        copy_for_rollback = copy.deepcopy({"alias": m, "original": m})
        self.assertIs(copy_for_rollback["alias"], copy_for_rollback["original"])
        self.assertIsNot(copy_for_rollback["alias"], m)
        dispatch_map("remove", clone, "a")
        self.assertIs(dispatch_map("get", m, "a"), value)


class PineMatrixTests(unittest.TestCase):
    def test_shape_get_set_and_exact_bounds(self):
        grid = construct_matrix("matrix.new", "float", 2, 3, 0)
        dispatch_matrix("set", grid, 1, 2, 9)
        self.assertEqual(dispatch_matrix("get", grid, 1, 2), 9.0)
        self.assertEqual(dispatch_matrix("rows", grid), 2)
        self.assertEqual(dispatch_matrix("columns", grid), 3)
        self.assertEqual(dispatch_matrix("elements_count", grid), 6)
        for r, c in ((0, 3), (2, 2), (False, 1), (-1, 1)):
            with self.assertRaises(PineCollectionError):
                dispatch_matrix("get", grid, r, c)
        with self.assertRaises(PineCollectionError):
            dispatch_matrix("set", grid, 0, 1, PineMap("int", "int"))
        with self.assertRaises(PineCollectionError):
            construct_matrix("new", "int", 1000, 1000, 1)
        self.assertEqual(dispatch_matrix("elements_count", construct_matrix("new", "int")), 0)
        self.assertIn("transpose", MATRIX_METHODS)

    def test_row_column_transpose_and_swap_do_not_share_slots(self):
        grid = PineMatrix("int", 2, 3, 0)
        for r in range(2):
            for c in range(3):
                dispatch_matrix("set", grid, r, c, r * 3 + c)
        self.assertEqual(dispatch_matrix("row", grid, 0).values, (0, 1, 2))
        self.assertEqual(dispatch_matrix("col", grid, 1).values, (1, 4))
        self.assertEqual([x.values for x in grid.row_arrays()], [(0, 1, 2), (3, 4, 5)])
        col = dispatch_matrix("col", grid, 1)
        dispatch_array("set", col, 1, 50)
        self.assertEqual(dispatch_matrix("get", grid, 1, 1), 4)
        transposed = dispatch_matrix("transpose", grid)
        self.assertEqual(dispatch_matrix("row", transposed, 2).values, (2, 5))
        dispatch_matrix("swap_rows", grid, 0, 1)
        dispatch_matrix("swap_columns", grid, 0, 2)
        self.assertEqual(dispatch_matrix("row", grid, 0).values, (5, 4, 3))

    def test_udt_refs_and_copy(self):
        p = Point(PineArray("int", (1,)))
        grid = PineMatrix("Point", 1, 2, p, kind)
        alias = grid
        clone = dispatch_matrix("copy", grid)
        row = dispatch_matrix("row", grid, 0)
        self.assertIs(row[0], p)
        self.assertIs(row[0], row[1])
        dispatch_array("set", row[0].members, 0, 12)
        self.assertEqual(dispatch_matrix("get", clone, 0, 1).members.values, (12,))
        dispatch_matrix("set", clone, 0, 1, None)
        self.assertIs(dispatch_matrix("get", alias, 0, 1), p)

    def test_reshape_and_submatrix_keep_row_major_order_and_copy_slots(self):
        grid = PineMatrix("int", 2, 3, 0)
        for r in range(2):
            for c in range(3):
                dispatch_matrix("set", grid, r, c, r * 3 + c)
        result = dispatch_matrix("matrix.submatrix", grid, 0, 2, 1, 3)
        self.assertEqual([r.values for r in result.row_arrays()], [(1, 2), (4, 5)])
        dispatch_matrix("set", result, 0, 0, 99)
        self.assertEqual(dispatch_matrix("get", grid, 0, 1), 1)
        with self.assertRaises(PineCollectionError):
            dispatch_matrix("reshape", grid, 2, 2)
        self.assertEqual((grid.row_count, grid.column_count), (2, 3))
        alias = grid
        dispatch_matrix("reshape", grid, 3, 2)
        self.assertEqual([r.values for r in alias.row_arrays()], [(0, 1), (2, 3), (4, 5)])
        self.assertEqual(dispatch_matrix("submatrix", grid, 1).row_count, 2)
        for args in [(-1,), (2, 1), (0, 4), (False,), (0, 3, 0, 3)]:
            with self.assertRaises(PineCollectionError):
                dispatch_matrix("submatrix", grid, *args)

    def test_fill_and_reverse_preserve_shape_and_aliases(self):
        grid = PineMatrix("int", 2, 3, 0)
        dispatch_matrix("fill", grid, 7, 1, 2, 1, 3)
        self.assertEqual([r.values for r in grid.row_arrays()], [(0,0,0), (0,7,7)])
        dispatch_matrix("matrix.reverse", grid)
        self.assertEqual([r.values for r in grid.row_arrays()], [(7,7,0), (0,0,0)])
        for bad in [(9, 2, 1), (9, 0, 3), (9, 0, 2, -1, 2), ("invalid",)]:
            with self.assertRaises(PineCollectionError):
                dispatch_matrix("fill", grid, *bad)
            self.assertEqual([r.values for r in grid.row_arrays()], [(7,7,0), (0,0,0)])
        ref = Point(PineArray("int", (1,)))
        refs = construct_matrix("new", "Point", 2, 3, None, reference_type=kind)
        dispatch_matrix("fill", refs, ref)
        dispatch_matrix("reverse", refs)
        for row in refs.row_arrays():
            self.assertTrue(all(cell is ref for cell in row.values))

    def test_fill_and_reverse_are_rolled_back_for_committed_matrix(self):
        from pine_object_journal import ObjectMutationJournal
        grid = PineMatrix("int", 2, 3, 0)
        dispatch_matrix("set", grid, 0, 2, 5)
        journal = ObjectMutationJournal({id(grid)})
        journal.record_collection(grid, "fill")
        dispatch_matrix("fill", grid, 7, 1)
        journal.record_collection(grid, "reverse")
        dispatch_matrix("reverse", grid)
        self.assertEqual(len(journal), 1)
        journal.rollback()
        self.assertEqual([r.values for r in grid.row_arrays()], [(0,0,5), (0,0,0)])
