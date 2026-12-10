"""Structural fixtures only; the actual replay is private and opt-in."""
from copy import deepcopy
from decimal import Decimal
from unittest import TestCase
from unittest.mock import patch

from ahv10_acceptance import AcceptanceError, ORIGIN, PIN
from ahv10_native_extension import ledger_digest
from ahv10_native_state import FIELDS, PHASE, StateChunk, StateRow
from ahv10_state_receipt import FORMAT, LEDGERS, LOCAL_FIELDS, compare


def case():
    first=StateRow(0,ORIGIN,ORIGIN+1000,dict.fromkeys(FIELDS,Decimal(10))
                   | {"equity":Decimal(10000),"buy":True,"sell":False,"exit_update_requested":False})
    second=StateRow(1,ORIGIN+1000,ORIGIN+2000,first.values)
    rows=[{"time":x.open_ms,"time_close":x.close_ms,
           "evaluation":{k:x.values[k] for k in LOCAL_FIELDS}} for x in (first,second)]
    original={key:[key] for key in LEDGERS}
    observer=dict(format=FORMAT,phase=PHASE,runtime_sha256="test stage",
        pinned_source_sha256=PIN["source"],legacy_native_values=2673,
        inputs_count=87, rows_sha256=ledger_digest(rows), rows=rows,
        ledger_counts=dict.fromkeys(LEDGERS,1),
        ledger_sha256={k:ledger_digest(original[k]) for k in LEDGERS})
    chunks=[StateChunk(0,1,(first,),"test-first"),StateChunk(1,2,(second,),"test-second")]
    return original,observer,chunks


class TestCachedObserver(TestCase):
    def setUp(self):
        ctx=patch.multiple("ahv10_state_receipt",EXTENDED_BARS=2,LAST_CLOSE=ORIGIN+2000,
                          runtime_fingerprint=lambda:"test stage",assert_extended_receipt=lambda original:original)
        ctx.start()
        self.addCleanup(ctx.stop)

    def test_full_and_partial_compare_same_saved_receipt(self):
        original,obs,chunks=case()
        hashed_state=obs["rows_sha256"]
        full=compare(obs,original,chunks[::-1],start=0,end=2)
        self.assertTrue(full["full_archive"])
        self.assertIsNone(full["first_difference"])
        self.assertEqual(full["local_rows_sha256"],hashed_state)
        self.assertEqual(sum(full["matched"].values()),len(LOCAL_FIELDS)*2)
        self.assertEqual(full["local_unavailable"],["capital_held","native_max_drawdown"])
        partial=compare(obs,original,chunks[1:],start=1,end=2)
        self.assertFalse(partial["full_archive"])
        self.assertEqual(partial["native_receipts"],["test-second"])
        self.assertIsNone(partial["drawdown"])

    def test_reject_stale_revision_mutation_and_ledger_mismatch(self):
        original,obs,chunks=case()
        with self.assertRaisesRegex(AcceptanceError,"stale"):
            compare(obs|{"runtime_sha256":"old"},original,chunks,end=2)
        wrong=deepcopy(obs)
        wrong["rows"][0]["evaluation"]["equity"]=Decimal(9999)
        with self.assertRaisesRegex(AcceptanceError,"hash changed"):
            compare(wrong,original,chunks,end=2)
        with self.assertRaisesRegex(AcceptanceError,"changed the uninstrumented"):
            compare(obs,original|{"fills":["different"]},chunks,end=2)
        with self.assertRaisesRegex(AcceptanceError,"coverage differs"):
            compare(obs,original,chunks[:1],end=2)


class EngineFingerprint(TestCase):
    def test_tracks_lazy_transitive_imports_not_unrelated_files(self):
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from ahv10_state_receipt import runtime_fingerprint
        with TemporaryDirectory() as directory:
            base=Path(directory)
            (base/"pine_runtime.py").write_text("def run():\n    from pine_dependency import entity\n")
            dep=base/"pine_dependency.py"
            dep.write_text("entity = 1\n")
            with patch("ahv10_state_receipt.__file__",str(base/"ahv10_state_receipt.py")):
                first=runtime_fingerprint()
                (base/"pine_unrelated.py").write_text("helper = 7\n")
                self.assertEqual(runtime_fingerprint(),first)
                dep.write_text("entity = 2\n")
                self.assertNotEqual(runtime_fingerprint(),first)
