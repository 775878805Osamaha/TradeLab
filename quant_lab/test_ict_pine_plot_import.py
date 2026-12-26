from datetime import datetime, timezone
import csv
import io
import unittest

from engine_compare import TraceError
from ict_pine_plot_import import ALIASES, normalize
from ict_pine_parity import PINS


START=1764547200000


def export_fixture(model, *, fix=None, n=2):
    cols=["time","open","OMX_BAR_OPEN_MS","OMX_BAR_CLOSE_MS"]
    if model=="fractal":
        cols+=["OMX_CAPTURE_ERROR_COUNT"]
    _,_,features=PINS[model]
    meta={"model":model,"symbol":"BINANCE:BTCUSDT","timeframe":"5m","settings_sha256":"a"*64,
          "inputs_sha256":"b"*64,"features":list(features),"start_utc":"2025-12-01T00:00:00Z",
          "end_utc_exclusive":"2025-12-01T00:10:00Z"}
    for f in features:
        g=ALIASES.get(model,{}).get(f,f)
        for d in ("BULLISH","BEARISH"):
            cols += [f"OMX_{g}_{d}_{k}" for k in ("ANCHOR_MS","LOW","HIGH")]
            if model=="forever":
                cols += [f"OMX_{g}_{d}_COUNT"]
    rows=[]
    for j in range(n):
        t=START+j*300000
        r={key:"0" if key.endswith("COUNT") else "" for key in cols}
        r.update({"time":str(t//1000),"open":"95","OMX_BAR_OPEN_MS":str(t),"OMX_BAR_CLOSE_MS":str(t+300000)})
        prefix=f"OMX_{ALIASES.get(model,{}).get(features[0],features[0])}_BULLISH_"
        if j==1:
            r.update({prefix+"ANCHOR_MS":str(START),prefix+"LOW":"94.12",prefix+"HIGH":"95.25"})
            if model=="forever":
                r[prefix+"COUNT"]="1"
        rows.append(r)
    if fix:
        fix(cols,rows)
    b=io.StringIO(newline="")
    w=csv.writer(b)
    w.writerow([f"OMEX: {k}" if k.startswith("OMX_") else k for k in cols])
    for row in rows:
        w.writerow([row.get(k,"") for k in cols])
    return b.getvalue().encode(),meta


class PlotImportTests(unittest.TestCase):
    def test_confirmed_different_from_anchor_and_closed_grid(self):
        r=normalize(*export_fixture("forever"))
        self.assertEqual(r["candles"][0]["events"],[])
        event=r["candles"][1]["events"][0]
        self.assertEqual((event["feature"],event["low"],event["high"]),("FVG","94.12","95.25"))
        self.assertNotEqual(event["anchor_at"],event["confirmed_at"])
        self.assertEqual(event["confirmed_at"],r["candles"][1]["close"])

    def test_fractal_alias(self):
        r=normalize(*export_fixture("fractal"))
        self.assertEqual(r["candles"][1]["events"][0]["feature"],"LIQUIDITY_SWEEP")

    def test_count_overflow_fails_instead_of_dropping(self):
        def overflow(cols,rows):
            rows[1]["OMX_FVG_BULLISH_COUNT"]="2"
        with self.assertRaisesRegex(TraceError,"unrepresentable"):
            normalize(*export_fixture("forever",fix=overflow))

    def test_fractal_dropped_event_incomplete_and_grid(self):
        def err(cols,rows):
            rows[1]["OMX_CAPTURE_ERROR_COUNT"]="1"
        with self.assertRaisesRegex(TraceError,"overflow/error"):
            normalize(*export_fixture("fractal",fix=err))
        def level(cols,rows):
            rows[1]["OMX_C2_BULLISH_LOW"]=""
        with self.assertRaisesRegex(TraceError,"incomplete"):
            normalize(*export_fixture("fractal",fix=level))
        with self.assertRaisesRegex(TraceError,"truncated"):
            normalize(*export_fixture("fractal",n=1))

    def test_wrong_millis_and_ambiguous_columns(self):
        def wrong(cols,rows):
            rows[1]["OMX_BAR_OPEN_MS"]=str(START)
        with self.assertRaisesRegex(TraceError,"candle mismatch"):
            normalize(*export_fixture("fractal",fix=wrong))
        def dup(cols,rows):
            cols.append("OMX_BAR_OPEN_MS")
        with self.assertRaisesRegex(TraceError,"duplicate plot"):
            normalize(*export_fixture("forever",fix=dup))


if __name__=="__main__":
    unittest.main()
