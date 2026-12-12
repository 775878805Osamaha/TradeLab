from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import json
import unittest

from research_knowledge import load_for_role, index_snapshot, REVISION

BASE=Path(__file__).resolve().parent/"knowledge"/"awesome-claude-trading.json"


class KnowledgeTests(unittest.TestCase):
    def test_pinned_index_advisory_only(self):
        pin=sha256(BASE.read_bytes()).hexdigest()
        for role in ("strategy_researcher","quant_auditor","learning_agent"):
            result=load_for_role(BASE,pin,role)
            self.assertEqual(result["revision"],REVISION)
            self.assertEqual((len(result["strategies"]),len(result["examples"])),(44,13))
            self.assertEqual(len({x["family"] for x in result["strategies"]}),7)
            self.assertFalse(result["execution_allowed"])
            self.assertEqual(sum(x["primary_paper_verified"] for x in result["strategies"]),3)
            self.assertTrue(all(x["executed"] is False for x in result["examples"]))
            self.assertTrue(all(REVISION in x["article_url"] for x in result["strategies"]))

    def test_bad_pin_and_approval_roles_fail_closed(self):
        with self.assertRaisesRegex(ValueError,"checksum"):
            load_for_role(BASE,"0"*64,"strategy_researcher")
        for role in ("risk_officer","execution_trader","independent_validator"):
            with self.assertRaisesRegex(ValueError,"no research-reference"):
                load_for_role(BASE,sha256(BASE.read_bytes()).hexdigest(),role)

    def test_transport_grants_rejected_even_if_caller_pins_tampered_bytes(self):
        with TemporaryDirectory() as temp:
            f=Path(temp)/"bad.json"
            x=json.loads(BASE.read_bytes())
            x["execution_allowed"]=True
            b=json.dumps(x).encode(); f.write_bytes(b)
            with self.assertRaisesRegex(ValueError,"contract"):
                load_for_role(f,sha256(b).hexdigest(),"strategy_researcher")
            with self.assertRaisesRegex(ValueError,"immutable Git"):
                index_snapshot(Path(temp),"main")
