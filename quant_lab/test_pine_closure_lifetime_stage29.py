"""Fixed-owned closures must not retain abandoned VM or immutable TA windows."""
import gc
import unittest
from weakref import ref
from pine_runtime import Bar, PineRuntime
from pine_ta_extended import DynamicExtremaCall
from pine_ta_snapshot import snapshot_ta


class RuntimeClosureLifetime(unittest.TestCase):
    def assert_drains_without_gc(self, make):
        enabled = gc.isenabled()
        gc.disable()
        try:
            watched = make()
            self.assertIsNone(watched())
        finally:
            if enabled:
                gc.enable()

    def test_step_does_not_leave_self_owned_runtime_cycle(self):
        def scenario():
            runtime = PineRuntime('//@version=6\nindicator("Lifetime")\nplot(close)')
            runtime.step(Bar(0,60000,1.,2.,1.,2.,1.))
            return ref(runtime)
        self.assert_drains_without_gc(scenario)

    def test_snapshot_does_not_leave_alias_memo_cycle(self):
        def scenario():
            source = DynamicExtremaCall("highest")
            source.update(7.,2)
            clone = snapshot_ta(source)
            self.assertEqual(list(source.values), list(clone.values))
            return ref(clone)
        self.assert_drains_without_gc(scenario)
