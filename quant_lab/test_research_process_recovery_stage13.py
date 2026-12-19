from pathlib import Path
from tempfile import TemporaryDirectory
import os
import unittest

from research_process_recovery_stage13 import ARCHIVE, run, prepare


class Stage13RecoveryHarnessTests(unittest.TestCase):
    def test_bad_date_rejected_before_archive_access(self):
        if os.sys.platform != "linux":
            self.skipTest("Linux worker diagnostic")
        with self.assertRaisesRegex(ValueError,"explicit UTC"):
            run(Path("/not-an-approved-source"),acquired_utc="2026-12-10T09:13:06")

    def test_bogus_archive_fails_without_enqueuing(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            archive=root/(ARCHIVE+".zip")
            archive.write_bytes(b"not the trusted public archive")
            (root/(archive.name+".CHECKSUM")).write_text(f"{'0'*64}  {archive.name}\n")
            with self.assertRaisesRegex(ValueError,"SHA-256 mismatch"):
                prepare(root,root,"2026-12-10T09:13:06+00:00")
            self.assertFalse((root/"development.csv").exists())


@unittest.skipUnless(os.getenv("TRADELAB_STAGE13_ARCHIVES"),"local verified Binance archive required")
class Stage13WorkerCrashIntegration(unittest.TestCase):
    def test_real_worker_abort_and_recovery_after_two_commit_boundaries(self):
        result=run(Path(os.environ["TRADELAB_STAGE13_ARCHIVES"]),
                   acquired_utc="2026-12-10T09:13:06+00:00")
        self.assertFalse(result["reserved_holdout_read"])
        self.assertFalse(result["real_orders_submitted"])
        self.assertEqual(result["provenance"]["development_bars"],595)
        self.assertEqual(result["variants"],800)
        self.assertEqual(result["validation_passed"],0)
        self.assertEqual(result["clean_result_sha256"],
                         "0bf0cd15df8fa72bdcbe6ec360d26c12c0ed07805bed9e4e15f8efde18994110")
        a,b=result["scenario_results"]
        self.assertFalse(a["abandoned_artifact_verified"])
        self.assertTrue(b["abandoned_artifact_verified"])
        for x in (a,b):
            self.assertTrue(x["stale_rejected_while_gen2_active"])
            self.assertTrue(x["duplicate_reopen_no_work"])
            self.assertTrue(x["report_byte_identical_to_clean"])
            self.assertEqual(x["audit_events"],[(0,"queued"),(1,"claimed"),(1,"expired_queued"),
                                                (2,"claimed"),(2,"completed")])


if __name__=="__main__":
    unittest.main()
