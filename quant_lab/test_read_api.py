from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

try:
    from fastapi.testclient import TestClient
except ImportError as exc:
    raise unittest.SkipTest("Optional API dependencies not installed") from exc

from local_worker import LocalLab
from read_api import create_app
from test_local_worker import sample_for_api


class ReadApiTests(unittest.TestCase):
    def setUp(self):
        tmp=TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.parent=Path(tmp.name)
        self.lab=LocalLab(self.parent/"lab")
        self.token="test_only_"+"C"*32
        self.headers={"Authorization":"Bearer "+self.token}
        self.client=TestClient(create_app(self.lab.root,self.token))
        self.addCleanup(self.client.close)

    def test_no_secrets_or_mutation_routes(self):
        for path in ("/v1/dashboard","/v1/research/jobs",
                     "/v1/research/jobs/"+"b"*64+"/report"):
            missing=self.client.get(path)
            self.assertEqual(missing.status_code,401)
            self.assertEqual(missing.headers["Cache-Control"],"no-store")
            self.assertEqual(self.client.get(path,headers={"Authorization":"Bearer "+"X"*32}).status_code,401)
        self.assertEqual(self.client.get("/openapi.json").status_code,404)
        self.assertEqual(self.client.post("/v1/research/jobs",headers=self.headers).status_code,405)
        self.assertEqual(self.client.post("/v1/paper/orders",headers=self.headers).status_code,404)
        self.assertEqual(self.client.get("/v1/research/jobs?limit=500",headers=self.headers).status_code,422)

    def test_worker_result_and_audit_are_real_and_checked_at_read_time(self):
        csv,manifest=sample_for_api(self.parent)
        job=self.lab.enqueue_development("api-test",csv,manifest,500)
        path="/v1/research/jobs/"+job
        visible=self.client.get(path,headers=self.headers).json()
        self.assertEqual(visible["state"],"queued")
        self.assertNotIn("lease_token",visible)
        self.assertNotIn("request_id",visible)
        self.assertEqual(self.client.get(path+"/report",headers=self.headers).status_code,409)
        self.lab.once()
        upload=self.client.get(path+"/report",headers=self.headers)
        self.assertEqual(upload.status_code,200)
        self.assertEqual(upload.headers["x-report-sha256"],sha256(upload.content).hexdigest())
        self.assertEqual(upload.json()["variants_tested"],800)
        self.assertFalse(upload.json()["risk_approval"])
        self.assertEqual(self.client.get("/v1/dashboard",headers=self.headers).json()["jobs"]["completed"],1)
        result=self.lab.root/upload.headers["x-report-sha256"]
        result.write_text(json.dumps({"queue_job_id":job,"stage":"development","risk_approval":True}))
        self.assertEqual(self.client.get(path+"/report",headers=self.headers).status_code,503)

    def test_validates_configuration_and_unknown_ids(self):
        with self.assertRaisesRegex(RuntimeError,"strong"):
            create_app(self.lab.root,"short")
        self.assertEqual(self.client.get("/v1/research/jobs/not-a-digest",headers=self.headers).status_code,404)
        self.assertEqual(self.client.get("/v1/research/jobs/"+"0"*64,headers=self.headers).status_code,404)


if __name__=="__main__":
    unittest.main()
