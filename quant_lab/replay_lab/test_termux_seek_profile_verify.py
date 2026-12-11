import hashlib
import json
import unittest

from verify_termux_seek_profile import verify, MANIFEST, TREE, PROJECTION, ORDINALS


def build():
    rows = []
    for arm in range(1, 5):
        for ordinal in ORDINALS:
            active = ordinal == ORDINALS[-1]
            row = {"arm": arm, "ordinal": ordinal, "profiled": arm in (2, 3),
                   "tier": "active" if active else "disk",
                   "processed_bars": 4, "plain_c_calls": int(not active),
                   "wall_ns": 1_000_000, "thread_cpu_ns": 900_000,
                   "off_cpu_ns": 100_000, "scheduler_runqueue_ns": None}
            if row["profiled"]:
                row["exclusive_phases"] = {
                    "plain_c_decode": {"wall_ns": 50_000, "thread_cpu_ns": 50_000, "calls": 1},
                    "gc_gen_2": {"wall_ns": 200_000, "thread_cpu_ns": 200_000, "calls": 1},
                }
                row.update(unattributed_wall_ns=750_000, unattributed_thread_cpu_ns=650_000)
            rows.append(row)
    return {"schema": 1, "case": "seek-profile", "deck_manifest_sha256": MANIFEST,
            "git_tree": TREE, "not_release_or_device_attestation": True,
            "peak_rss_kib": 10,
            "platform": {"execution": "termux_arm64_device", "abi": "arm64-v8a",
                         "machine": "aarch64", "android_api": 33, "page_bytes": 4096},
            "result": {"index_anchors": 638, "index_unchanged": True, "matched": 68,
                       "matched_projection_sha256": PROJECTION, "selected_ordinals": ORDINALS, "rows": rows}}


def checked(data):
    raw = json.dumps(data).encode()
    return verify(raw, hashlib.sha256(raw).hexdigest())


class VerifyReceipt(unittest.TestCase):
    def test_means_and_missing_scheduler(self):
        ans = checked(build())
        self.assertEqual(ans["indexed_sample"], 64)
        self.assertEqual(ans["profiled_indexed_sample"], 32)
        self.assertIsNone(ans["mean_indexed_runqueue_ms_when_available"])
        self.assertEqual(ans["indexed_cpu_fraction"], .9)
        self.assertEqual(ans["phase_means"]["GC"]["wall_ms"], .2)

    def test_fences_corruption_and_changed_runtime_path(self):
        bad = build()
        bad["result"]["rows"][len(ORDINALS)]["processed_bars"] = 5
        with self.assertRaisesRegex(ValueError, "path"):
            checked(bad)
        bad = build()
        bad["result"]["rows"][len(ORDINALS)]["unattributed_wall_ns"] -= 1
        with self.assertRaisesRegex(ValueError, "accounting"):
            checked(bad)
        with self.assertRaisesRegex(ValueError, "file identity"):
            verify(b"{}", "1" * 64)


if __name__ == "__main__":
    unittest.main()
