from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest

try:
    import duckdb
    import talib
except ImportError as exc:
    raise unittest.SkipTest("optional warehouse and indicator dependencies required") from exc

from desk_runtime import development_cycle, verify_audit
from test_local_worker import sample_for_api


class DeskRuntimeTests(unittest.TestCase):
    def test_executes_audited_stage_graph_without_opening_holdout_or_orders(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            a,b=sample_for_api(root)
            dest=root/"cycle"
            r=development_cycle(a,b,dest,approved_sha256=sha256(a.read_bytes()).hexdigest(),
                   approved_manifest_sha256=sha256(b.read_bytes()).hexdigest(),study_bars=500)
            self.assertEqual((r["registered_roles"],r["roles_executed"],r["roles_blocked"]),(13,8,5))
            self.assertFalse(r["final_holdout_opened"])
            self.assertFalse(r["live_trading"])
            audit=[json.loads(line) for line in (dest/"audit.jsonl").read_text().splitlines()]
            self.assertEqual(len(audit),13)
            states={a["role"]:a["state"] for a in audit}
            self.assertEqual(states["independent_validator"],"blocked")
            self.assertEqual(states["execution_trader"],"blocked")
            self.assertEqual(states["data_engineer"],"executed")
            self.assertEqual(states["quant_auditor"],"executed")
            self.assertEqual(states["strategy_optimizer"],"executed")
            self.assertEqual(json.loads((dest/"cycle.json").read_text()),r)
            self.assertEqual(verify_audit(dest/"audit.jsonl",r["audit_head_sha256"]),
                             r["audit_head_sha256"])
            log=dest/"audit.jsonl"
            lines=log.read_text().splitlines()
            log.write_text("\n".join(lines[:-1])+"\n")
            with self.assertRaisesRegex(ValueError,"owner pin"):
                verify_audit(log,r["audit_head_sha256"])

    def test_wrong_approval_prevents_queue_creation(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            a,b=sample_for_api(root)
            dest=root/"cycle"
            with self.assertRaisesRegex(ValueError,"approved development"):
                development_cycle(a,b,dest,approved_sha256="0"*64,
                    approved_manifest_sha256=sha256(b.read_bytes()).hexdigest(),study_bars=500)
            self.assertFalse((dest/"jobs").exists())
