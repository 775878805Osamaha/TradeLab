from datetime import datetime, timezone
import csv
import hashlib
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from local_worker import LocalLab


class LocalWorkerTests(unittest.TestCase):
    def sample(self, parent):
        src=parent/"input.csv"
        with src.open("w",newline="") as f:
            out=csv.writer(f)
            for n in range(400):
                start=1735689600000+n*60000
                out.writerow([start,10,12,9,11,1,start+59999,11,2,1,10,0])
        meta=parent/"manifest.json"
        meta.write_text(json.dumps({"provider":"binance","symbol":"BTCUSDT","timeframe":"1m",
            "format":"binance_klines_csv","timestamp_unit":"ms",
            "extracted_at":datetime(2025,2,1,tzinfo=timezone.utc).isoformat(),
            "sha256":hashlib.sha256(src.read_bytes()).hexdigest()}))
        return src,meta

    def test_real_entry_point_recovers_immutable_copied_job(self):
        with TemporaryDirectory() as t:
            parent=Path(t)
            src,meta=self.sample(parent)
            root=parent/"lab"
            first=LocalLab(root)
            job=first.enqueue_development("sample-one",src,meta,500)
            self.assertEqual(first.queue.status(job)["state"],"queued")
            src.unlink()
            meta.unlink()
            restarted=LocalLab(root)
            self.assertEqual(restarted.once(),job)
            state=restarted.queue.status(job)
            self.assertEqual(state["state"],"completed")
            report=json.loads(restarted.get(state["result_sha256"]))
            self.assertEqual(report["variants_tested"],800)
            self.assertEqual(report["queue_job_id"],job)
            self.assertFalse(report["risk_approval"])
            self.assertIsNone(LocalLab(root).once())

    def test_artifact_tamper_cannot_publish(self):
        with TemporaryDirectory() as t:
            parent=Path(t)
            src,meta=self.sample(parent)
            lab=LocalLab(parent/"lab")
            job=lab.enqueue_development("tamper-test",src,meta,500)
            row=lab.queue.status(job)
            (lab.root/row["input_sha256"]).write_text("tampered")
            with self.assertRaisesRegex(ValueError,"integrity"):
                lab.once()
            self.assertIsNone(lab.queue.status(job)["result_sha256"])

    def test_reject_shared_root_and_wrong_split(self):
        with TemporaryDirectory() as t:
            parent=Path(t)
            shared=parent/"shared"
            shared.mkdir(mode=0o755)
            with self.assertRaisesRegex(ValueError,"owner-only"):
                LocalLab(shared)
            src,meta=self.sample(parent)
            with self.assertRaisesRegex(ValueError,"80%"):
                LocalLab(parent/"lab").enqueue_development("wrong-split",src,meta,600)

if __name__=="__main__":
    unittest.main()
