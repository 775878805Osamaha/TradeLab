from datetime import datetime, timedelta, timezone
from importlib.util import find_spec
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch

from lab import Idea
from market_data import Dataset, MarketBar
from performance import from_simulation, report_equity, write_arabic_html, write_csv

UTC = timezone.utc
START = datetime(2025,1,1,tzinfo=UTC)
HOUR = timedelta(hours=1)
SHA = "a"*64


def rows(values):
    return [(START+i*HOUR,v) for i,v in enumerate(values)]


def report(values, *, n=8760):
    return report_equity(rows(values),period=HOUR,periods_per_year=n,
                         annual_risk_free=.02,source_sha256=SHA)


class PerformanceTests(unittest.TestCase):
    def test_rejects_null_duplicate_gap_nonfinite_and_local_time(self):
        for invalid in (
            rows([100,None,102]),rows([100,float("nan"),102]),
            rows([100,True,102]),rows([100,0,102]),
            rows([100,101,102])[::-1],
            [(START,100),(START,101),(START+HOUR,102)],
            [(START,100),(START+HOUR,101),(START+3*HOUR,102)],
            [(START.replace(tzinfo=None),100),*rows([100,101,102])[1:]],
            [(START.astimezone(timezone(timedelta(hours=3))),100),*rows([100,101,102])[1:]],
        ):
            with self.subTest(invalid=invalid), self.assertRaises(ValueError):
                report_equity(invalid,period=HOUR,periods_per_year=8760,
                              annual_risk_free=0,source_sha256=SHA)

    def test_rejects_unbound_source_and_missing_annualization(self):
        for pp,rf,source in ((0,.02,SHA),(True,.02,SHA),(8760,-1,SHA),(8760,.02,"arbitrary")):
            with self.assertRaises(ValueError):
                report_equity(rows([1,1.01,1.02]),period=HOUR,periods_per_year=pp,
                              annual_risk_free=rf,source_sha256=source)

    def test_reference_mismatch_suppresses_dependent_metrics(self):
        with patch("performance._reference",return_value={"total_return": 9.0,
                                                            "max_drawdown":float("nan")}):
            r=report([1.,1.02,.98,1.01],n=2)
            self.assertEqual(r["status"],"mismatch")
            for k in ("total_return","max_drawdown","recovery_factor","calmar"):
                self.assertIsNone(r["metrics"][k])
            self.assertIsNone(r["parity"]["max_drawdown"]["quantstats"])
            self.assertFalse(r["live_trading"])
            json.dumps(r,allow_nan=False)

    def test_exports_no_active_html_and_refuse_overwrite(self):
        with tempfile.TemporaryDirectory() as tmp:
            base=Path(tmp); html=base/"report.html"; csv=base/"report.csv"
            r={"source_sha256":"<script>alert(1)</script>","status":"mismatch",
               "periods_per_year":8760,"annual_risk_free":0.,
               "metrics":{"annual_return":None},"parity":{}}
            write_arabic_html(r,html);write_csv(r,csv)
            text=html.read_text()
            self.assertIn('dir="rtl"',text)
            self.assertIn("غير متاح",text)
            self.assertNotIn("<script>",text)
            self.assertNotIn("http",text)
            self.assertIn("annual_return,,unavailable",csv.read_text(encoding="utf-8-sig"))
            with self.assertRaises(FileExistsError):write_csv(r,csv)
            with self.assertRaises(FileExistsError):write_arabic_html(r,html)


@unittest.skipUnless(find_spec("quantstats"), "install requirements-performance profile")
class QuantStatsActualTests(unittest.TestCase):
    def test_reference_runs_offline_and_matches_initial_loss(self):
        import quantstats
        with patch("quantstats.utils.download_returns",side_effect=AssertionError("download")), \
             patch("socket.socket.connect",side_effect=AssertionError("network")), \
             patch("socket.create_connection",side_effect=AssertionError("network")):
            r=report([100,90,90,91,93],n=4)
        self.assertEqual(quantstats.__version__,"0.0.86")
        self.assertEqual(r["status"],"verified")
        self.assertAlmostEqual(r["metrics"]["max_drawdown"],-.10)
        self.assertAlmostEqual(r["metrics"]["annual_return"],-.07)
        self.assertEqual(r["underwater"][0]["at"],(START+HOUR).isoformat())

    def test_rolling_and_benchmark_use_exact_grid_no_download(self):
        v=[100,101,102,103]; b=rows([10,10.1,10.05,10.2])
        r=report_equity(rows(v),period=HOUR,periods_per_year=8760,annual_risk_free=0,
                        source_sha256=SHA,rolling_window=2,benchmark=b,benchmark_source_sha256="b"*64)
        self.assertEqual(len(r["rolling"]),2)
        self.assertAlmostEqual(r["rolling"][0]["return"],.02)
        self.assertAlmostEqual(r["benchmark"]["excess_total_return"],.01)
        with self.assertRaisesRegex(ValueError,"exact same"):
            report_equity(rows(v),period=HOUR,periods_per_year=8760,annual_risk_free=0,
                          source_sha256=SHA,benchmark=b[:-1],benchmark_source_sha256="b"*64)

    def test_flat_and_short_undefined_are_null_not_zero(self):
        r=report([100]*12)
        self.assertEqual(r["status"],"verified")
        self.assertEqual(r["metrics"]["total_return"],0)
        self.assertEqual(r["metrics"]["annual_volatility"],0)
        for k in ("annual_return","annual_sharpe","calmar","normal_var_95_per_period",
                  "normal_cvar_95_per_period"):
            self.assertIsNone(r["metrics"][k])

    def test_simulated_trade_report_uses_audited_close_timestamps(self):
        candles=tuple(MarketBar(START+i*HOUR,x,x,x,x,100.,START+(i+1)*HOUR)
                      for i,x in enumerate([1.,1.1,1.2,1.1,.9,1.1,1.2,1.12,.9,1.]))
        r=from_simulation(Dataset(candles,{"timeframe":"1h","sha256":SHA}),Idea(2,3,0),
                          periods_per_year=8760,annual_risk_free=0)
        self.assertEqual(r["bars"],len(candles))
        self.assertEqual(r["status"],"verified")
        self.assertIn("tradelab_simulation_summary",r["parity"]["total_return"])
        self.assertGreater(r["trade_metrics"]["trades"],0)
        self.assertGreater(r["trade_metrics"]["average_holding_seconds"],0)
        self.assertEqual(r["scope"],"development_simulation_not_out_of_sample_or_approval")
