"""Structural fixtures only; the actual replay is private and opt-in."""
from copy import deepcopy
from dataclasses import replace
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

    def test_ohlcv_transport_requires_frozen_feed_and_flags_vintage_mismatch(self):
        from pine_context_archive import Candle
        original,obs,chunks=case()
        values=(Decimal(10),Decimal(12),Decimal(8),Decimal(11),Decimal(100))
        chunks=[replace(c,rows=(replace(c.rows[0],feed=values),)) for c in chunks]
        with self.assertRaisesRegex(AcceptanceError,"OHLCV-tagged logs require both locked feed roots"):
            compare(obs,original,chunks,end=2)
        gold=[Candle(row.open_ms,row.close_ms,*row.feed) for c in chunks for row in c.rows]
        self.assertFalse(compare(obs,original,chunks,end=2,gold_feed=gold)
                         ["state_grade_blocked_by_chart_feed"])
        gold[0]=replace(gold[0],volume=Decimal(99))
        result=compare(obs,original,chunks,end=2,gold_feed=gold)
        self.assertTrue(result["state_grade_blocked_by_chart_feed"])
        self.assertEqual(result["native_chart_ohlcv"]["differing"]["volume"],1)
        self.assertFalse(result["differing"])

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

class TestChartFeedVintage(TestCase):
    def test_identical_timeline_is_not_identical_vintage(self):
        from decimal import Decimal
        from ahv10_native_state import StateRow
        from ahv10_state_receipt import compare_gold_feed
        from pine_context_archive import Candle

        source=Candle(100,200,*map(Decimal,("42","45","40","43","310")))
        values=tuple(map(Decimal,("42","44","40","43","311")))
        mismatched=compare_gold_feed([StateRow(3,100,200,{},values)],[source])
        self.assertFalse(mismatched["verified"])
        self.assertEqual(mismatched["differing_bars"],1)
        self.assertEqual(mismatched["first_difference"],
                         {"index":3,"time":100,"field":"high","native":Decimal(44),"archive":Decimal(45)})
        self.assertEqual(mismatched["differing"],dict(open=0,high=1,low=0,close=0,volume=1))
        self.assertTrue(compare_gold_feed(
            [StateRow(3,100,200,{},tuple(map(Decimal,("42","45","40","43","310"))))],
            [source])["verified"])
        with self.assertRaisesRegex(AcceptanceError,"missing archived main-feed evidence"):
            compare_gold_feed([StateRow(3,100,200,{})],[source])
