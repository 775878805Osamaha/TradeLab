from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
try:
    from fastapi.testclient import TestClient
    import duckdb
except ImportError as exc:
    raise unittest.SkipTest("optional API and DuckDB dependencies required") from exc

from local_worker import LocalLab
from read_api import create_app
from test_local_worker import sample_for_api
from warehouse import DevelopmentApproval, Warehouse


class DataCenterTest(unittest.TestCase):
    def test_archive_evidence_only_and_no_credential_disclosure(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            lab=LocalLab(root/"lab")
            w=Warehouse(root/"archive")
            csv,manifest=sample_for_api(root)
            sid=sha256(csv.read_bytes()).hexdigest()
            pin=w.publish_development(csv,manifest,approval=DevelopmentApproval(
                sid,sha256(manifest.read_bytes()).hexdigest(),500))
            analyst="a"*40
            engineer="d"*40
            owner="o"*40
            app=create_app(lab.root,owner,{"performance_analyst":analyst,"data_engineer":engineer},
                           w.root,{sid:pin["receipt_sha256"]})
            with TestClient(app) as client:
                path="/v1/data-center"
                self.assertEqual(client.get(path,headers={"Authorization":"Bearer "+analyst}).status_code,403)
                h={"Authorization":"Bearer "+engineer}
                r=client.get(path,headers=h).json()
                self.assertFalse(r["live_sources_connected"])
                self.assertEqual(r["datasets"][0]["data"]["bar_count"],400)
                self.assertEqual(r["datasets"][0]["status"],"archived_receipt_verified")
                self.assertNotIn("scope",r["datasets"][0]["data"])
                self.assertNotIn("source_uri",r["datasets"][0]["data"])
                with (w.root/sid/"receipt.json").open("w") as target:
                    json.dump({"receipt_sha256":"f"*64},target)
                self.assertEqual(client.get(path,headers=h).json()["datasets"][0]["status"],
                                 "archive_receipt_unavailable")
