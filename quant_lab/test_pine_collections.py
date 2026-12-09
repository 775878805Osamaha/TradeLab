"""Pine v6 array IDs and bounded, typed operations."""
import copy
import unittest
from dataclasses import dataclass
from itertools import repeat

from pine_collections import (
    MAX_ARRAY_SIZE, PineArray, PineCollectionError, construct_array, dispatch_array,
)


@dataclass
class Envelope:
    values: PineArray


def reference_type(obj):
    return "Envelope" if isinstance(obj, Envelope) else None


class PineArrayTests(unittest.TestCase):
    def test_legacy_and_generic_constructors(self):
        self.assertEqual(construct_array("array.new", "int", 2).values, (None, None))
        self.assertEqual(construct_array("array.new_bool", None, 2).values, (False, False))
        self.assertEqual(construct_array("array.new_float", None, 2, 4).values, (4.0, 4.0))
        self.assertEqual(construct_array("new", "int").values, ())

    def test_from_infers_type_and_can_use_explicit_type_for_na(self):
        self.assertEqual(construct_array("array.from", None, 1, 2.5).element_type, "float")
        self.assertEqual(construct_array("from", "int", None, None).values, (None, None))
        for args in [(True, 2), (None, None), ()]:
            with self.assertRaises(PineCollectionError):
                construct_array("from", None, *args)

    def test_mutators_and_both_forms_dispatch_to_same_identity(self):
        a = PineArray("int", (1, 2))
        alias = a
        dispatch_array("array.push", a, 3)
        dispatch_array("unshift", alias, 0)
        dispatch_array("set", alias, 1, 9)
        self.assertEqual(dispatch_array("size", a), 4)
        self.assertEqual(dispatch_array("first", a), 0)
        self.assertEqual(dispatch_array("last", a), 3)
        self.assertEqual(dispatch_array("shift", a), 0)
        self.assertEqual(dispatch_array("pop", alias), 3)
        self.assertEqual(a.values, (9, 2))
        dispatch_array("clear", a)
        self.assertEqual(alias.values, ())

    def test_negative_indexing_and_end_insertion(self):
        a = PineArray("int", (1, 2, 3))
        self.assertEqual(dispatch_array("get", a, -3), 1)
        dispatch_array("set", a, -1, 5)
        dispatch_array("insert", a, -1, 4)
        dispatch_array("insert", a, len(a), 6)
        self.assertEqual(dispatch_array("remove", a, -2), 5)
        self.assertEqual(a.values, (1, 2, 4, 6))

    def test_bounds_type_and_arity_rejected_before_mutation(self):
        a = PineArray("int", (1,))
        for method, args in (("get", (1,)), ("get", (-2,)), ("set", (0, True)),
                             ("insert", (2, 1)), ("insert", (False, 1)),
                             ("push", ()), ("arbitrary", (1,))):
            with self.subTest(method=method, args=args):
                with self.assertRaises(PineCollectionError):
                    dispatch_array(method, a, *args)
        self.assertEqual(a.values, (1,))
        for method in ("last", "first", "pop", "shift"):
            with self.assertRaises(PineCollectionError):
                dispatch_array(method, PineArray("bool"))
        with self.assertRaises(PineCollectionError):
            dispatch_array("size", None)

    def test_na_and_nonfinite_policy(self):
        with self.assertRaises(PineCollectionError):
            PineArray("bool", (None,))
        with self.assertRaises(PineCollectionError):
            PineArray("float", (float("nan"),))
        with self.assertRaises(PineCollectionError):
            PineArray("float", (float("inf"),))
        self.assertIsNone(PineArray("float", (None,))[0])

    def test_reference_copy_preserves_nested_udt_identity(self):
        child = PineArray("float", (1,))
        outer = Envelope(child)
        a = construct_array("new", "Envelope", 2, outer, reference_type=reference_type)
        shallow = dispatch_array("copy", a)
        self.assertIsNot(a, shallow)
        self.assertIs(shallow[1], a[0])
        dispatch_array("set", shallow[0].values, 0, 42)
        self.assertEqual(a[1].values.values, (42.0,))
        dispatch_array("pop", shallow)
        self.assertEqual(len(a), 2)
        clone = copy.deepcopy(a)
        self.assertIs(clone[0], clone[1])
        self.assertIsNot(clone[0], a[0])

    def test_direct_array_of_arrays_is_not_pine(self):
        child = PineArray("int", (1,))
        with self.assertRaises(PineCollectionError):
            construct_array("new", "array<int>")
        with self.assertRaises(PineCollectionError):
            dispatch_array("push", PineArray("int"), child)
        with self.assertRaises(PineCollectionError):
            PineArray("Envelope", (object(),), reference_type)

    def test_size_limit_is_checked_before_growth(self):
        a = construct_array("new", "int", MAX_ARRAY_SIZE, 1)
        with self.assertRaises(PineCollectionError):
            dispatch_array("push", a, 2)
        self.assertEqual(len(a), MAX_ARRAY_SIZE)
        with self.assertRaises(PineCollectionError):
            construct_array("new", "int", MAX_ARRAY_SIZE + 1)
        with self.assertRaises(PineCollectionError):
            PineArray("int", repeat(1, MAX_ARRAY_SIZE + 1))

    def test_optional_array_search_and_reverse(self):
        a = PineArray("int", (5, 8, 5))
        self.assertEqual(dispatch_array("indexof", a, 5), 0)
        self.assertEqual(dispatch_array("lastindexof", a, 5), 2)
        self.assertEqual(dispatch_array("indexof", a, 7), -1)
        self.assertFalse(dispatch_array("includes", a, 7))
        dispatch_array("reverse", a)
        self.assertEqual(a.values, (5, 8, 5))



    def test_fill_and_join_from_forever_capture(self):
        from pine_collections import ARRAY_FACTORIES, ARRAY_METHODS
        self.assertIn("new_string", ARRAY_FACTORIES)
        self.assertIn("fill", ARRAY_METHODS)
        a = construct_array("new_int", None, 4, 2)
        dispatch_array("fill", a, 0, 1, 3)
        self.assertEqual(a.values, (2, 0, 0, 2))
        dispatch_array("fill", a, None)
        self.assertEqual(a.values, (None,) * 4)
        with self.assertRaises(PineCollectionError):
            dispatch_array("fill", a, 1, 2, 5)
        s = construct_array("from", None, "London", "New York")
        self.assertEqual(dispatch_array("join", s, " | "), "London | New York")
