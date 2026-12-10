from dataclasses import replace
from pathlib import Path
import sys
from threading import Event
import unittest

from .contract import execute
from .resource_profiles import (
    Admission, CapacityError, DeviceCapacity, MIB, ProfileName,
    evaluate_graph, experimental_profiles,
)
from .supervised_worker import supervise


def fixture(count=1):
    return {
        "version": 1, "script": '//@version=6\nindicator("Offline gate")\nplot(ta.ema(close, 4))',
        "inputs": {}, "context": {"symbol": "TEST:PAIR", "timeframe": "1", "mode": "historical",
                                  "statement_budget": 10000}, "response": "summary",
        "updates": [[i*60000, (i+1)*60000, 10, 12, 9, 11, 1, True] for i in range(count)],
    }


class ProfilesTests(unittest.TestCase):
    def test_forever_shape_classifies_without_redefining_cells(self):
        profiles = experimental_profiles()
        state = {"logical_cells": 100096, "references": 29000, "checkpoint_bytes": 32*MIB}
        self.assertEqual(evaluate_graph(profiles[ProfileName.STANDARD], **state), ("logical_cells",))
        self.assertEqual(evaluate_graph(profiles[ProfileName.HEAVY], **state), ("logical_cells",))
        self.assertEqual(evaluate_graph(profiles[ProfileName.ANALYSIS], **state), ())
        self.assertEqual(evaluate_graph(profiles[ProfileName.ANALYSIS], logical_cells=250001,
                                        references=20), ("logical_cells",))
        with self.assertRaises(ValueError):
            replace(profiles[ProfileName.STANDARD], logical_cells=100001)

    def test_reservations_are_atomic_and_fail_closed_after_error(self):
        profile = experimental_profiles()[ProfileName.STANDARD]
        manager = Admission(DeviceCapacity(2*profile.reserved_bytes, 4))
        with self.assertRaisesRegex(RuntimeError,"witness"):
            with manager.reserve(profile), manager.reserve(profile):
                self.assertEqual(manager.state, (2,2*profile.reserved_bytes))
                with self.assertRaises(CapacityError):
                    with manager.reserve(profile):
                        self.fail("accepted more than capacity")
                raise RuntimeError("witness")
        self.assertEqual(manager.state,(0,0))

    def test_checkpoint_reservation_has_independent_capacity_dimension(self):
        profiles = experimental_profiles()
        heavy = profiles[ProfileName.HEAVY]
        manager = Admission(DeviceCapacity(heavy.worker_rss_bytes,2))
        with self.assertRaises(CapacityError):
            with manager.reserve(heavy):
                self.fail("ignored owned snapshots")


@unittest.skipUnless(sys.platform.startswith("linux") and Path("/proc/self/stat").is_file(),
                     "Linux procfs required for native resource receipts")
class WorkerTests(unittest.TestCase):
    def setUp(self):
        self.manager = Admission(DeviceCapacity(512*MIB,2))
        self.standard = experimental_profiles()[ProfileName.STANDARD]

    def test_independent_process_matches_exact_wire_digest(self):
        req = fixture(64)
        receipt = supervise(req, admission=self.manager, profile=self.standard)
        self.assertEqual(receipt.status, "ok")
        self.assertEqual(receipt.result["output_sha256"],execute(req)["output_sha256"])
        self.assertGreater(receipt.process_peak_rss_bytes, 0)
        self.assertGreater(receipt.cpu_seconds, 0)
        self.assertEqual(self.manager.state,(0,0))

    def test_large_host_does_not_contaminate_worker_rss_peak(self):
        inherited = bytearray(132*MIB)
        receipt = supervise(fixture(10), admission=self.manager, profile=self.standard)
        self.assertEqual(inherited[-1], 0)  # retain the allocated parent through the fork
        self.assertEqual(receipt.status,"ok")
        self.assertLess(receipt.process_peak_rss_bytes, self.standard.worker_rss_bytes)

    def test_out_of_rss_rejects_entire_result(self):
        constrained = replace(self.standard, worker_rss_bytes=1*MIB)
        receipt = supervise(fixture(10), admission=self.manager, profile=constrained)
        self.assertEqual(receipt.status, "rss_budget")
        self.assertIsNone(receipt.result)
        self.assertEqual(self.manager.state,(0,0))
        self.assertEqual(supervise(fixture(),admission=self.manager,profile=self.standard).status,"ok")

    def test_running_cancel_not_publish_old_results(self):
        stop = Event()
        with self.assertRaises(ValueError):
            supervise(fixture(),admission=self.manager,
                      profile=experimental_profiles()[ProfileName.ANALYSIS])
        req = fixture(15_000)
        rounds = 0
        def stop_after_polls():
            nonlocal rounds
            rounds += 1
            if rounds == 6:
                stop.set()
            return stop.is_set()
        receipt = supervise(req, admission=self.manager, profile=self.standard, cancelled=stop_after_polls)
        self.assertEqual(receipt.status,"cancelled")
        self.assertIsNone(receipt.result)
        self.assertEqual(self.manager.state,(0,0))

    def test_native_wall_timeout_and_cpu_no_partial_output(self):
        req = fixture(100_000)
        for bounds, expected in (((1, 1),"wall_budget"),((1, 4),"cpu_budget")):
            with self.subTest(bounds=bounds):
                constrained = replace(self.standard, cpu_seconds=bounds[0], wall_seconds=bounds[1])
                receipt = supervise(req, admission=self.manager, profile=constrained)
                self.assertEqual(receipt.status,expected)
                self.assertIsNone(receipt.result)
                self.assertEqual(self.manager.state,(0,0))
