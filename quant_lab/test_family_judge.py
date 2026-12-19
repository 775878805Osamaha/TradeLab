from dataclasses import asdict
from hashlib import sha256
import json
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

import family_judge
from family_judge import ENGINE, evaluate
from market_data import load_dataset
from pipeline import digest, bind_final_database
from research_families import catalog, development_families
from test_local_worker import sample_for_api


def fixture(root):
    a,b = sample_for_api(root)
    observed = load_dataset(a,b)
    c,d = root/"final.csv",root/"final.json"
    # Constant synthetic data, for proof that no synthetic result activates execution.
    tail = [row.split(",") for row in a.read_text().splitlines()[:100]]
    for row in tail:
        for col in (0,6):
            row[col] = str(int(row[col]) + 400*60000)
    c.write_text("".join(",".join(row)+"\n" for row in tail))
    meta = json.loads(b.read_text())
    meta["sha256"] = sha256(c.read_bytes()).hexdigest()
    d.write_text(json.dumps(meta))
    report = development_families(observed,500)
    terms = dict(study_bars=500, development_sha=observed.receipt["sha256"],
                 development_manifest_sha=observed.receipt["manifest_sha256"],
                 development_report_sha=digest(report), final_sha=meta["sha256"],
                 final_manifest_sha=sha256(d.read_bytes()).hexdigest(),
                 ledger=root/"shared-judge.sqlite")
    return (a,b,c,d),report,terms


class FamilyJudgeTests(unittest.TestCase):
    def test_zero_survivors_and_wrong_hash_do_not_read_either_final_file(self):
        with TemporaryDirectory() as tmp:
            args,report,terms = fixture(Path(tmp))
            self.assertFalse(report["validation_passed"])
            with patch.object(family_judge,"load_dataset",wraps=load_dataset) as loader:
                with self.assertRaisesRegex(ValueError,"no validation survivor"):
                    evaluate(*args,**terms)
                loader.assert_called_once_with(*args[:2])
            self.assertFalse(terms["ledger"].exists())
            with patch.object(family_judge,"load_dataset",wraps=load_dataset) as loader:
                with self.assertRaisesRegex(ValueError,"report differs"):
                    evaluate(*args,**{**terms,"development_report_sha":"a"*64})
                loader.assert_called_once_with(*args[:2])

    def test_validated_route_still_never_approves_and_reserves_shared_window(self):
        with TemporaryDirectory() as tmp:
            args,report,terms = fixture(Path(tmp))
            # Inject a qualified DEVELOPMENT result only, not a positive holdout
            # verdict; the actual holdout simulation and shared ledger run below.
            report["validation_passed"]=1
            report["candidates"]=[{"idea":asdict(catalog()[0]),"validation":{
                "passed":True,"cost_scenarios":{"2.0":{"return":.03,"max_drawdown":.01}}}}]
            terms["development_report_sha"]=digest(report)
            with patch.object(family_judge,"development_families",return_value=report):
                result=evaluate(*args,**terms)
                self.assertEqual(result["engine"],ENGINE)
                self.assertEqual(result["window"]["bars"],100)
                self.assertFalse(result["verdict"]["passed"])
                for flag in ("approval","risk_approval","execution_allowed","live_trading"):
                    self.assertFalse(result[flag])
                # Prepopulate the shared key with a distinct digest (simulating
                # another engine already consuming this instrument window).
                db=bind_final_database(terms["ledger"])
                try:
                    self.assertEqual(db.execute("SELECT count(*) FROM final_runs").fetchone(),(1,))
                    db.execute("UPDATE final_runs SET development_digest=?",("legacy-digest",))
                finally:
                    db.close()
                with self.assertRaisesRegex(ValueError,"overlapping holdout already used"):
                    evaluate(*args,**terms)

    def test_untrusted_paths_fail_before_loading_any_market_file(self):
        with TemporaryDirectory() as tmp:
            root=Path(tmp)
            args,_,terms=fixture(root)
            public=root/"public"
            public.mkdir(mode=0o755)
            with patch.object(family_judge,"load_dataset") as loader:
                with self.assertRaisesRegex(ValueError,"owner-only"):
                    evaluate(*args,**{**terms,"ledger":public/"judge.sqlite"})
                (root/"shortcut").symlink_to(terms["ledger"])
                with self.assertRaisesRegex(ValueError,"symlink"):
                    evaluate(*args,**{**terms,"ledger":root/"shortcut"})
                loader.assert_not_called()


if __name__=="__main__":
    unittest.main()
