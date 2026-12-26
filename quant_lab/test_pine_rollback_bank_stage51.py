"""Fast scalar bank has the same transactional semantics as deepcopy."""
from unittest import TestCase
from unittest.mock import patch

from pine_runtime import Bar, PineError, PineRuntime, _snapshot_rollback_bank


class RollbackBankTests(TestCase):
    def test_exact_atomic_values_keep_references_without_deepcopy(self):
        source = {"a": 123, "b": None, "c": True, "d": -0.0, "e": "EUR"}
        with patch("pine_runtime.deepcopy", side_effect=AssertionError):
            candidate = _snapshot_rollback_bank(source)
        self.assertIsNot(candidate, source)
        self.assertEqual(list(candidate), list(source))
        for name in source:
            self.assertIs(candidate[name], source[name])
        candidate["a"] = 9
        self.assertEqual(source["a"], 123)

    def test_nonexact_values_preserve_cycles_and_shared_roots(self):
        class CustomString(str):
            def __deepcopy__(self, memo):
                return "copy hook called"

        cycle = []
        source = {"cycle": cycle, "alias": cycle, "custom": CustomString("custom")}
        cycle.append(source)
        candidate = _snapshot_rollback_bank(source)
        self.assertIsNot(candidate, source)
        self.assertIs(candidate["cycle"], candidate["alias"])
        self.assertIs(candidate, candidate["cycle"][0])
        self.assertEqual(candidate["custom"], "copy hook called")

    def test_evaluation_error_cannot_publish_scalar_working_state(self):
        program = PineRuntime('''//@version=6
indicator("Scope rollback witness")
var int visits = 0
visits += 1
if bar_index == 1
    array.get(array.new<int>(1), 99)
plot(visits)
''')
        program.step(Bar(0, 60000, 5, 6, 4, 5, 1))
        before = program.persistent
        with self.assertRaisesRegex(PineError, "outside size"):
            program.step(Bar(60000, 120000, 5, 6, 4, 5, 1))
        self.assertIs(program.persistent, before)
        self.assertEqual(program.persistent["visits"], 1)
        self.assertEqual(program.count, 1)
