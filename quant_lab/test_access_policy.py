from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from access_policy import OWNER, READ_GRANTS, ROLE_NAMES, permits

try:
    from fastapi.testclient import TestClient
except ImportError:
    TestClient = None


class AccessTests(unittest.TestCase):
    def test_no_role_can_write_or_trade_or_read_sealed_data(self):
        self.assertEqual(len(ROLE_NAMES),13)
        self.assertEqual(set(READ_GRANTS)-{OWNER},set(ROLE_NAMES))
        for role in READ_GRANTS:
            for capability in ("order:submit","risk:edit","holdout:read","job:enqueue"):
                self.assertFalse(permits(role,capability))
        self.assertFalse(permits("unrecognized","reports:read"))

    @unittest.skipUnless(TestClient is not None, "API dependencies not installed")
    def test_role_tokens_only_grant_declared_reads(self):
        from local_worker import LocalLab
        from read_api import create_app
        with TemporaryDirectory() as tmp:
            lab=LocalLab(Path(tmp)/"spool")
            owner="O"*40
            monitor="M"*40
            analyst="A"*40
            with self.assertRaisesRegex(RuntimeError,"role configuration"):
                create_app(lab.root,owner,{"market_scout":owner})
            with self.assertRaisesRegex(RuntimeError,"role configuration"):
                create_app(lab.root,owner,{"execution_trader":"T"*40})
            app=create_app(lab.root,owner,{"infrastructure_engineer":monitor,
                                          "performance_analyst":analyst})
            with TestClient(app) as client:
                def get(path,t):
                    return client.get(path,headers={"Authorization":"Bearer "+t})
                self.assertEqual(get("/v1/dashboard",monitor).status_code,200)
                self.assertEqual(get("/v1/research/jobs",monitor).status_code,200)
                self.assertEqual(get("/v1/research/jobs/"+"a"*64+"/report",monitor).status_code,403)
                self.assertEqual(get("/v1/dashboard",analyst).status_code,403)
                self.assertEqual(get("/v1/access/roles",monitor).status_code,403)
                result=get("/v1/access/roles",owner)
                self.assertEqual(result.status_code,200)
                self.assertEqual(len(result.json()["roles"]),13)
                self.assertFalse(result.json()["agent_runtime_connected"])
