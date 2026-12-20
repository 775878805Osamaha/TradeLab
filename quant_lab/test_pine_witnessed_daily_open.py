"""The only unoffset HTF exception uses a committed chart-open observation."""
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from pine_feed_context import RequestContext, RequestObservation
from pine_frontend import PineError
from pine_replay_checkpoint_store import ReplayCheckpointStore
from pine_replay_session import PineReplaySession, ReplayScript
from pine_runtime import Bar, PineRuntime

M=60000
D=1440*M
SYMBOL="EX:A"

def bar(t,w,p):
    return Bar(t,t+w,p,p+2,p-1,p+1,3)

def source(raw="open",frame="D",symbol="syminfo.tickerid",gaps="off"):
    return ('//@version=6\nindicator("period opening")\n'
            f'plot(request.security({symbol},"{frame}",{raw},'
            f'gaps=barmerge.gaps_{gaps},lookahead=barmerge.lookahead_on),"requested")')

def options(remote=None):
    return {"chart_standard":True,"exchange_timezone":"UTC",
            "feeds":{(SYMBOL,"D"):remote or [bar(0,D,999),bar(D,D,777)]}}

def engine(script=None,**profiles):
    return PineRuntime(script or source(),chart_symbol=SYMBOL,chart_timeframe="3",
                       **(options()|profiles))

def output(rt,rows,mode="historical"):
    return [dict(rt.step(x,mode=mode).plots)["requested"] for x in rows]

class WitnessedDailyOpenTests(unittest.TestCase):
    def test_history_replay_gaps_warmup_and_future_poison(self):
        rows=[bar(0,3*M,101),bar(3*M,3*M,191),bar(12*M,3*M,310),
              bar(D,3*M,122),bar(D+3*M,3*M,190)]
        for mode in ("historical","replay"):
            self.assertEqual(output(engine(),rows,mode),[101,101,101,122,122])
            self.assertEqual(output(engine(source(gaps="on")),rows,mode),[101,None,None,122,None])
            self.assertEqual(output(engine(),rows[1:],mode),[None,None,122,122])
            changed=options([bar(0,D,65000),bar(D,D,42000)])
            self.assertEqual(output(engine(**changed),rows,mode),[101,101,101,122,122])
        # A skipped opening is not manufactured from the previous day.
        self.assertEqual(output(engine(),[rows[0],rows[4]]),[101,None])

    def test_no_exception_for_final_or_transformed_prices(self):
        for field in ("high","low","close","volume","math.abs(open)"):
            with self.subTest(field=field),self.assertRaisesRegex(PineError,"future data"):
                engine(source(field)).step(bar(0,3*M,9))
        for profile in ({"chart_standard":False},{"exchange_timezone":"America/New_York"}):
            with self.assertRaisesRegex(PineError,"future data"):
                engine(**profile).step(bar(0,3*M,9))
        with self.assertRaisesRegex(PineError,"future data"):
            engine(source(symbol="ticker.heikinashi(syminfo.tickerid)")).step(bar(0,3*M,9))
        with self.assertRaisesRegex(PineError,"future data"):
            engine(source(symbol='"EX:B"'),feeds={("EX:B","D"):[bar(0,D,25)]}).step(bar(0,3*M,9))
        with self.assertRaisesRegex(PineError,"future data"):
            engine(feeds={},observed_feeds={(SYMBOL,"D"):[bar(0,D,25)]}).step(bar(0,3*M,9))

    def test_realtime_open_does_not_change_when_high_low_close_change(self):
        rt=engine()
        ctx=RequestContext("realtime")
        first=bar(0,3*M,101)
        self.assertEqual(dict(rt.step(first,mode="realtime",confirmed=False,
              request_context=ctx,request_observation=RequestObservation(0)).plots)["requested"],101)
        committed=Bar(0,3*M,101,150,90,139,9)
        self.assertEqual(dict(rt.step(committed,mode="realtime",confirmed=True,
              request_context=ctx,request_observation=RequestObservation(3*M)).plots)["requested"],101)
        self.assertEqual(output(rt,[bar(3*M,3*M,191)]),[101])

    def test_prior_5m_confirmation_on_3m_grid_never_reads_straddled_future(self):
        available=[bar(i*5*M,5*M,100+i*10) for i in range(5)]
        chart=[bar(i*3*M,3*M,10+i) for i in range(6)]
        def ask(raw,rows):
            return output(engine(source(raw,frame="5"),feeds={(SYMBOL,"5"):rows}),chart)
        self.assertEqual(ask("close[1]",available),[None,None,101,101,111,121])
        self.assertEqual(ask("close[1] + 1",available),[None,None,102,102,112,122])
        poison=available[:4]+[bar(20*M,5*M,99999)]
        self.assertEqual(ask("close[1]",poison),[None,None,101,101,111,121])
        with self.assertRaises(PineError):
            ask("close",available)

    def test_indexed_checkpoint_reuses_only_witnessed_open(self):
        rows=tuple(bar(i*3*M,3*M,100+i) for i in range(20))
        scripts=(ReplayScript("daily",source(),options()),)
        with TemporaryDirectory() as root,ReplayCheckpointStore(root) as store:
            def build():
                return PineReplaySession(rows,scripts,symbol=SYMBOL,timeframe="3",
                                         checkpoint_store=store,stride=8,max_checkpoints=0)
            first=build()
            a=first.seek(16)
            self.assertGreater(first.persist_checkpoint(),0)
            next_frame=first.seek(19)
            second=build()
            after=second.seek(16)
            self.assertEqual(after.processed_bars,0)
            self.assertEqual(after.scripts,a.scripts)
            self.assertEqual(second.seek(19).scripts,next_frame.scripts)
