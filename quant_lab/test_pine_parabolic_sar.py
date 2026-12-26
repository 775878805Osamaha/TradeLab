"""Parabolic SAR streaming rules from TradingView's published SAR guide."""
import unittest
from tempfile import TemporaryDirectory

from pine_frontend import PineError
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import ReplayScript
from pine_runtime import Bar, PineRuntime
from pine_ta_extended import ParabolicSARCall
from test_pine_replay_session import create

# Three rising extremes, a stop/reverse in each direction, and a capped
# acceleration that lifts the stop only after the prior two lows permit it.
HLC = ((11,9,10), (13,10,12), (15,11,14), (16,12,15),
       (14,8,9), (13,7,8), (17,10,16), (18,11,17), (18,10,17))
EXPECTED = (None, 9, 9, 10, 16, 16, 7, 7, 9.2)
SRC = '''
indicator("SAR local oracle")
plot(ta.sar(0.1,0.1,0.3))
plot(ta.sar(max=0.3,start=0.1,inc=0.1))
'''
M=60_000

def bar(i, row):
    h,l,c=row
    return Bar(M*i,M*(i+1),c,h,l,c,1)

def values(tick):
    return tuple(v for _,v in tick.plots)


class ParabolicSARTests(unittest.TestCase):
    def test_exact_seed_clamp_and_reversals_for_both_versions(self):
        for v in (5,6):
            p=PineRuntime(f"//@version={v}\n"+SRC)
            for i,(row,want) in enumerate(zip(HLC,EXPECTED)):
                with self.subTest(version=v, row=i):
                    self.assertEqual(values(p.step(bar(i,row))),(want,want))

    def test_realtime_reversal_preview_cannot_commit_acceleration_or_side(self):
        h=PineRuntime("//@version=6\n"+SRC)
        live=PineRuntime("//@version=6\n"+SRC)
        for i,row in enumerate(HLC):
            curr=bar(i,row)
            live.step(Bar(curr.time,curr.time_close,curr.open,curr.high,curr.low,curr.low,1),
                      mode="realtime",confirmed=False)
            self.assertEqual(values(live.step(curr,mode="realtime")),values(h.step(curr)))

    def test_missing_rows_reset_and_malformed_settings_are_rejected(self):
        kernel=ParabolicSARCall()
        def offer(h,l,c):
            return kernel.update(h,l,c,0.1,0.1,0.3)
        self.assertEqual([offer(*row) for row in HLC[:3]],list(EXPECTED[:3]))
        self.assertIsNone(offer(None,None,None))
        self.assertIsNone(offer(*HLC[3]))
        self.assertEqual(offer(*HLC[4]),16)
        with self.assertRaisesRegex(ValueError,"changing"):
            kernel.update(*HLC[5],0.1,0.05,0.3)
        with self.assertRaisesRegex(PineError,"requires"):
            PineRuntime("//@version=6\nindicator('bad')\nplot(ta.sar(.2,.02,.1))").step(bar(0,HLC[0]))

    def test_equal_penetration_does_not_trigger_strict_reversal(self):
        kernel=ParabolicSARCall()
        self.assertIsNone(kernel.update(11,9,10,0,0,0.25))
        self.assertEqual(kernel.update(12,10,11,0,0,0.25),9)
        self.assertEqual(kernel.update(13,9,11,0,0,0.25),9)
        self.assertEqual(kernel.update(10,8,9,0,0,0.25),13)

    def test_durable_replay_keeps_sar_after_loaded_checkpoint(self):
        bars=tuple(bar(i,HLC[i%len(HLC)]) for i in range(44))
        scripts=(ReplayScript("sar","//@version=6\n"+SRC),)
        with TemporaryDirectory() as root:
            with ReplayCheckpointStore(root) as store:
                a=create(bars,scripts,checkpoint_store=store,max_checkpoints=0)
                a.seek(18)
                self.assertGreater(a.persist_checkpoint(),0)
                expected=a.seek(38).scripts
            with ReplayCheckpointStore(root) as store:
                b=create(bars,scripts,checkpoint_store=store,max_checkpoints=0)
                self.assertEqual(b.seek(18).processed_bars,0)
                self.assertEqual(b.checkpoint_restore_status,("disk",0))
                self.assertEqual(b.seek(38).scripts,expected)
