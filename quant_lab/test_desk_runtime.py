from hashlib import sha256
from importlib.util import find_spec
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
from test_desk_portfolio import make_sample
from test_research_knowledge import BASE as KNOWLEDGE_INDEX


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

    def test_development_manager_attributes_drawdown_without_risk_approval(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            a, b = make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)
            dest = root/"cycle"
            result = development_cycle(a.csv, a.manifest, dest, approved_sha256=a.csv_sha256,
                approved_manifest_sha256=a.manifest_sha256, study_bars=500, portfolio_inputs=[b],
                portfolio_benchmark_only=True, portfolio_risk_attribution=True)
            events = {e["role"]: e for e in result["events"] if e["state"] != "observation"}
            payload = (dest/"portfolio.json").read_bytes()
            self.assertEqual(sha256(payload).hexdigest(), events["portfolio_manager"]["result"]["result_sha256"])
            report = json.loads(payload)
            self.assertFalse(report["risk_approval"] or report["execution_allowed"] or result["final_holdout_opened"])
            for role in ("risk_officer","execution_trader"):
                self.assertEqual(events[role]["state"], "blocked")
            self.assertIn("deepest_drawdown", report["variance_attribution"]["evaluation"])

    @unittest.skipUnless(find_spec("skfolio"), "optional skfolio absent")
    def test_approved_portfolio_result_is_audited_without_executing(self):
        with TemporaryDirectory() as tmp:
            root = Path(tmp)
            a = make_sample(root, "BTCUSDT", 1)
            b = make_sample(root, "ETHUSDT", 2)
            dest = root/"cycle"
            result = development_cycle(a.csv,a.manifest,dest,
                approved_sha256=a.csv_sha256,approved_manifest_sha256=a.manifest_sha256,
                study_bars=500,portfolio_inputs=[b],diverse_research=True,
                research_index=(KNOWLEDGE_INDEX,sha256(KNOWLEDGE_INDEX.read_bytes()).hexdigest()))
            events = {e["role"]:e for e in result["events"]}
            self.assertEqual(events["portfolio_manager"]["state"],"executed")
            for blocked in ("independent_validator","risk_officer","execution_trader"):
                self.assertEqual(events[blocked]["state"],"blocked")
            payload = (dest/"portfolio.json").read_bytes()
            self.assertEqual(sha256(payload).hexdigest(),
                             events["portfolio_manager"]["result"]["result_sha256"])
            self.assertFalse(json.loads(payload)["execution_allowed"])
            research = (dest/"research-families.json").read_bytes()
            diagnostic = events["strategy_researcher"]["result"]
            self.assertEqual(sha256(research).hexdigest(),diagnostic["additional_family_report_sha256"])
            self.assertEqual((diagnostic["families"],diagnostic["variants"]),(5,896))
            self.assertIsNone(json.loads(research)["selected"])
            observed = {e["role"]:e for e in result["events"] if e["state"] == "observation"}
            self.assertEqual(set(observed), {"independent_validator","risk_officer","execution_trader","strategy_researcher"})
            self.assertFalse(observed["independent_validator"]["result"]["final_data_read"])
            self.assertEqual(observed["strategy_researcher"]["result"]["strategies"],44)
            self.assertFalse(observed["strategy_researcher"]["result"]["instructions_executed"])
            self.assertFalse(observed["risk_officer"]["result"]["risk_approval"])
            self.assertEqual(observed["execution_trader"]["result"]["orders_submitted"],0)
            self.assertFalse(result["final_holdout_opened"])

    def test_wrong_approval_prevents_queue_creation(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            a,b=sample_for_api(root)
            dest=root/"cycle"
            with self.assertRaisesRegex(ValueError,"approved development"):
                development_cycle(a,b,dest,approved_sha256="0"*64,
                    approved_manifest_sha256=sha256(b.read_bytes()).hexdigest(),study_bars=500)
            self.assertFalse((dest/"jobs").exists())
