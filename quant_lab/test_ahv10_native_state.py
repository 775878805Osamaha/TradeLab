import csv
import io
from decimal import Decimal
import unittest
from unittest.mock import patch

from ahv10_acceptance import AcceptanceError, ORIGIN
from ahv10_native_state import (FIELDS, bind_chunks, capture_bounds, compare_state, load_chunk,
                                observer, PHASE, UNOBSERVABLE)


def native(start=1,end=3,*,omit_index=None,footer=True,origin=ORIGIN,number="42"):
    # Independent structural fixture, not TradingView data.
    out=io.StringIO()
    w=csv.writer(out)
    w.writerow(["Date","Message"])
    w.writerow(["irrelevant","header | not a state probe"])
    w.writerow(["","|".join(map(str,("AHV11STATE","META",start,end,origin,"TVC:GOLD","60",
                                  "America/New_York","10000",".001","60")))])
    for i in range(start,end):
        if i == omit_index:
            continue
        t=ORIGIN+i*3600000
        values=["1","0", "na",number,"1",number,number,number,number,"1","0","na",number,
                number,number,number,number,"1"]
        w.writerow(["","|".join(map(str,("AHV11STATE","BAR",i,t,t+3000000,*values)))])
    if footer:
        w.writerow(["",f"AHV11STATE|END|{start}|{end}|{ORIGIN+(end-1)*3600000+3000000}"])
    return out.getvalue().encode()


class TestNativeState(unittest.TestCase):
    def test_append_only_and_no_reuse_of_instrumented_source(self):
        from hashlib import sha256
        src=b"//@version=6\nstrategy(\"scope\")"
        with patch.dict("ahv10_native_state.PIN",{"source":sha256(src).hexdigest()}):
            p=observer(src,0,4000)
            self.assertTrue(p.startswith(src+b"\n"))
            self.assertNotIn(b"strategy.entry",p[len(src):])
            self.assertIn(b"strategy.max_drawdown",p)
            self.assertIn(b"strategy.opentrades.capital_held",p)
            with self.assertRaisesRegex(AcceptanceError,"pinned original"):
                observer(p,4000,8000)
        self.assertEqual(capture_bounds(8000,11481),(8000,11481))
        for a,b in [(0,4001),(8000,11482),(0,0),(True,2)]:
            with self.assertRaises(AcceptanceError):
                capture_bounds(a,b)

    def test_pack_two_historical_rows_per_log_cell_with_odd_tail(self):
        from hashlib import sha256
        src=b'//@version=6\nstrategy("scope")'
        with patch.dict("ahv10_native_state.PIN",{"source":sha256(src).hexdigest()}):
            merged=observer(src,0,11481,packed_pairs=True)
        self.assertIn(b' + htfTf + "|PACK2")',merged)
        self.assertIn(b'log.info(ahv11Deferred + "\\n" + ahv11Row)',merged)
        self.assertIn(b'if bar_index == 11480',merged)
        out=io.StringIO()
        old=list(csv.reader(io.StringIO(native(1,4).decode())))
        old[2][1]+="|PACK2"
        old[3][1]+="\n"+old.pop(4)[1]
        csv.writer(out).writerows(old)
        chunk=load_chunk(out.getvalue().encode())
        self.assertEqual([r.index for r in chunk.rows],[1,2,3])
        self.assertEqual(capture_bounds(0,11481,packed_pairs=True),(0,11481))
        self.assertEqual((11481+1)//2+2,5743)
        old[2][1]=old[2][1].replace("PACK2","PACKX")
        malformed=io.StringIO()
        csv.writer(malformed).writerows(old)
        with self.assertRaisesRegex(AcceptanceError,"unknown native state packing"):
            load_chunk(malformed.getvalue().encode())

    def test_packed_full_archive_transport_under_historical_log_cap(self):
        # Transport fixture only, not observed native outputs. Raw edges
        # retain the same count and epoch form as real Pine Logs cells.
        old=list(csv.reader(io.StringIO(native(0,11481).decode())))
        destination=io.StringIO()
        w=csv.writer(destination)
        w.writerows(old[:2])
        old[2][1]+="|PACK2"
        w.writerow(old[2])
        bars=old[3:-1]
        for i in range(0,len(bars),2):
            w.writerow(["","\n".join(r[1] for r in bars[i:i+2])])
        w.writerow(old[-1])
        packed=destination.getvalue()
        self.assertEqual(sum(1 for _ in csv.reader(io.StringIO(packed)))-2,5743)
        res=load_chunk(packed.encode())
        self.assertEqual(len(res.rows),11481)
        self.assertEqual(res.rows[-1].index,11480)
        missing_footer=packed[:packed.rfind("\n",0,len(packed)-1)+1]
        with self.assertRaisesRegex(AcceptanceError,"truncated"):
            load_chunk(missing_footer.encode())

    def test_chunks_exact_edges_allow_native_short_session_bars(self):
        c,d=load_chunk(native(1,2)),load_chunk(native(2,4))
        edges=[(r.open_ms,r.close_ms) for r in c.rows+d.rows]
        rows=bind_chunks((d,c),edges,start=1)
        self.assertEqual(tuple(r.index for r in rows),(1,2,3))
        self.assertIs(rows[0].values["buy"],True)
        self.assertIsNone(rows[1].values["raw_stop"])
        self.assertEqual(rows[-1].values["equity"],Decimal(42))
        self.assertEqual(len(rows[-1].values),len(FIELDS))
        with self.assertRaisesRegex(AcceptanceError,"index/edge differs"):
            bind_chunks((d,c),[(edges[0][0],edges[0][1]+1),*edges[1:]],start=1)
        with self.assertRaisesRegex(AcceptanceError,"coverage differs"):
            bind_chunks((d,d),edges,start=1)

    def test_reject_origin_change_gap_truncation_and_nonfinite(self):
        for raw in (native(origin=0),native(footer=False),native(omit_index=1),native(number="NaN"),native(number="1e100")):
            with self.assertRaises(AcceptanceError):
                load_chunk(raw)

    def test_phase_separation_and_first_native_mismatch(self):
        rows=load_chunk(native()).rows
        local=[{"time":n.open_ms,"time_close":n.close_ms,
                "evaluation":{"buy":1 if i==0 else True,"equity":"42.000000001", "raw_stop":None},
                "post_fill":{"position_size": "42","netprofit":"42"}}
               for i,n in enumerate(rows)]
        result=compare_state(rows,local)
        self.assertEqual(result["phase"],PHASE)
        self.assertEqual(result["matched"],{"equity":2,"buy":1,"raw_stop":2})
        self.assertEqual(result["differing"],{"buy":1})
        self.assertEqual(result["first_difference"]["field"],"buy")
        self.assertIn("netprofit",result["local_unavailable"])
        self.assertEqual(result["native_unobservable"],UNOBSERVABLE)

    def test_optional_main_chart_ohlcv_is_explicit_and_fails_closed(self):
        from hashlib import sha256
        src=b'//@version=6\nstrategy("scope")'
        with patch.dict("ahv10_native_state.PIN",{"source":sha256(src).hexdigest()}):
            for packing in (False,True):
                probe=observer(src,1,3,packed_pairs=packing,include_ohlcv=True)
                self.assertTrue(probe.startswith(src+b"\n"))
                self.assertIn(b' + "|OHLCV")',probe)
                self.assertIn(b' + "|" + ahv11Fmt(high)',probe)
                self.assertIn(b' + "|" + ahv11Fmt(volume)',probe)
        def packed(a, b):
            source=list(csv.reader(io.StringIO(native().decode())))
            source[2][1]+="|PACK2|OHLCV"
            source[3][1]+="|"+a+"\n"+source.pop(4)[1]+"|"+b
            result=io.StringIO()
            csv.writer(result).writerows(source)
            return result.getvalue().encode()
        valid="42|44|41|43|310"
        self.assertEqual(load_chunk(packed(valid,valid)).rows[0].feed,
                         tuple(map(Decimal,valid.split("|"))))
        self.assertIsNone(load_chunk(native()).rows[0].feed)
        for broken in ("42|40|41|43|310","42|44|41|43|na","42|44|41|43|-1","42|44|41|43"):
            with self.assertRaises(AcceptanceError):
                load_chunk(packed(valid,broken))
