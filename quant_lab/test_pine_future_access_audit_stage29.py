"""Check the offline auditor without altering a Pine source or a live budget."""
from hashlib import sha256
import json
from pathlib import Path
import unittest

from pine_compact_fields import CompactFields
from pine_future_access_audit import observe_future_reads
from pine_graph_ownership import audit_reachable_cells
from test_pine_runtime import bar, script
import pine_runtime
from pine_runtime import PineRuntime


class FutureAccessAuditTests(unittest.TestCase):
    def frozen_source(self):
        frozen = (Path(pine_runtime.__file__).with_name("pine")
                  / "forever_model_capture.pine").read_bytes()
        self.assertEqual(sha256(frozen).hexdigest(),
                         "0b6994007d46d7c76bda86bd88efd715aad5afeef9a0ba2c77581958d4373e33")
        return frozen.decode()

    def test_original_reads_copies_and_writes_on_committed_future(self):
        code = script("""type Rec
    int a
    int b
    int c
    int d
var Rec direct = Rec.new(1, 2, 3, 4)
var Rec copied = Rec.new(10, 20, 30, 40)
var array<Rec> held = array.new<Rec>(0)
if bar_index == 0
    held.push(direct)
int seen = 0
if bar_index == 1
    direct.b := 7
    seen := direct.a + direct.b
    direct.c += 1
    Rec duplicate = copied.copy()
    seen += duplicate.a
plot(seen)
""")
        runtime = PineRuntime(code, object_mutation_journal=True, compact_object_storage=True)
        reference = PineRuntime(code, object_mutation_journal=True, compact_object_storage=True)
        self.assertEqual(runtime.step(bar()), reference.step(bar()))
        before = audit_reachable_cells(runtime.persistent, cell_budget=100000)
        with observe_future_reads() as capture:
            cohort = capture(runtime.persistent, committed_bar=1, cell_budget=100000)
            # Host reads and graph inspection are not script witnesses.
            self.assertEqual(runtime.persistent["direct"].fields["d"], 4)
            self.assertEqual(audit_reachable_cells(runtime.persistent, cell_budget=100000), before)
            self.assertEqual(runtime.step(bar(1)), reference.step(bar(1)))
            data = cohort.snapshot(2)
        self.assertEqual(data["live_cells_at_checkpoint"], 9)
        self.assertEqual(data["live_references_at_checkpoint"], 3)
        self.assertEqual(data["untracked_cells_by_kind"], {"array:Rec": 1})
        self.assertEqual(data["udt_cells_by_original_value_access"]["udt:Rec"], {
            "cells": 8, "original_value_directly_read": 2,
            "copied_without_direct_read": 4, "overwritten_without_observed_use": 1,
            "not_observed": 1,
        })
        self.assertEqual(data["eligible_for_removal"], 0)
        self.assertNotIn(str(id(runtime.persistent["direct"])), json.dumps(data))

    def test_frozen_swing_promoter_can_consume_old_prefix(self):
        # Exercise the unmodified function extracted from the pinned capture.
        # Reading only the suffix now does not imply prefix death: removal of
        # the middle pivot can eventually bring arbitrarily old slots back.
        original = self.frozen_source()
        start = original.index("f_promoteSwingLevel(SwingPivot[]")
        end = original.index("\nf_promoteAnc(", start)
        promoter = original[start:end]
        code = script(f"""type SwingPivot
    float price
    int barTime
{promoter}
var array<SwingPivot> src = array.new<SwingPivot>(0)
var array<SwingPivot> dst = array.new<SwingPivot>(0)
if bar_index == 0
    for i = 1 to 16
        src.push(SwingPivot.new(float(i), i))
    src.push(SwingPivot.new(0.0, 17))
else
    f_promoteSwingLevel(src, dst, true)
plot(dst.size() == 0 ? 0 : dst.last().barTime)
""")
        runtime = PineRuntime(code, object_mutation_journal=True, compact_object_storage=True)
        runtime.step(bar())
        with observe_future_reads() as capture:
            cohort = capture(runtime.persistent, committed_bar=1, cell_budget=100000)
            observed = [runtime.step(bar(i)).plots[0][1] for i in range(1, 16)]
        self.assertEqual(observed, list(range(16, 1, -1)))
        self.assertEqual(cohort.snapshot(16)["udt_cells_by_original_value_access"]["udt:SwingPivot"],
                         {"cells": 34, "original_value_directly_read": 32,
                          "copied_without_direct_read": 0,
                          "overwritten_without_observed_use": 0, "not_observed": 2})

    def test_frozen_anchor_promoter_uses_old_price_timestamp_and_flag(self):
        source = self.frozen_source()
        start = source.index("f_promoteAnc(AnchorPivot[]")
        end = source.index("\nf_ictSwing(", start)
        code = script(f"""type AnchorPivot
    float price
    int barTime
    bool swept
{source[start:end]}
var array<AnchorPivot> src = array.new<AnchorPivot>(0)
var array<AnchorPivot> dst = array.new<AnchorPivot>(0)
if bar_index == 0
    for i = 1 to 32
        src.push(AnchorPivot.new(10.0 + float(i), i, false))
if bar_index == 1
    f_promoteAnc(src, dst, 1)
plot(dst.size() == 0 ? 0 : dst.last().price)
""")
        runtime = PineRuntime(code, object_mutation_journal=True, compact_object_storage=True)
        runtime.step(bar())
        with observe_future_reads() as capture:
            cohort = capture(runtime.persistent, committed_bar=1, cell_budget=100000)
            self.assertEqual(runtime.step(bar(1)).plots, (("Plot", 11.0),))
        data = cohort.snapshot(2)
        self.assertEqual(data["untracked_cells_by_kind"], {"array:AnchorPivot": 32})
        self.assertEqual(data["udt_cells_by_original_value_access"]["udt:AnchorPivot"],
                         {"cells": 96, "original_value_directly_read": 34,
                          "copied_without_direct_read": 0,
                          "overwritten_without_observed_use": 0, "not_observed": 62})

    def test_restores_hooks_even_after_nested_or_failed_invocation(self):
        original = CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy
        with self.assertRaises(ZeroDivisionError):
            with observe_future_reads():
                with self.assertRaisesRegex(RuntimeError, "already active"):
                    with observe_future_reads():
                        pass
                1 / 0
        self.assertEqual((CompactFields.__getitem__, CompactFields.__setitem__, CompactFields.copy), original)


if __name__ == "__main__":
    unittest.main()
