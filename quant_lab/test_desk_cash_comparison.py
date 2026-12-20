"""Cash invariants, protected identity, and independently pinned public BTC tape."""
from dataclasses import replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal as D
from hashlib import sha256
import json
from importlib.metadata import PackageNotFoundError, version
import os
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
import zipfile

import desk_cash_comparison as cash
from history_engine.backtest import BacktestCancelled
from local_worker import LocalLab
from market_data import MarketBar
from pipeline import canonical
import test_desk_agent_ablation as fixture_module


def bars(*prices):
    start = datetime(2025, 1, 1, tzinfo=timezone.utc)
    for index, price in enumerate(prices):
        t = start + timedelta(hours=index)
        yield MarketBar(t, price, price, price, price, 100, t+timedelta(hours=1))


class CashAccounting(unittest.TestCase):
    def test_next_open_precision_two_sided_cost_and_cash(self):
        b = tuple(bars(100, 99, 105))
        terms = cash.Terms(D("100"),D("1"),D("0.01"),D("1"),1,D("0.1"),D(0))
        report, ledger = cash.simulate(b,(1,-1,0), terms)
        self.assertEqual(report["closed_trades"],1)
        first,last = ledger["fills"]
        self.assertEqual((first["price"],D(first["quantity"]), D(first["cash_after"])),
                         ("100",D("0.9"),D("9.1")))
        self.assertEqual((last["price"],D(last["fee"]),D(report["cash"])),
                         ("104",D("0.936"),D("101.764")))
        self.assertEqual(D(ledger["closed"][0]["net"]),D("1.764"))
        self.assertEqual(first["open_ms"],first["signal_ms"])
        self.assertEqual(ledger["curve"][0]["cash"],"100")
        self.assertEqual(D(report["realized"])+D(report["unrealized"]),D(report["net_profit"]))

    def test_insufficient_cash_minimum_and_no_future_pending(self):
        b = tuple(bars(10, 1000, 90))
        terms = cash.Terms(capital=D("1"),quantity_step=D("1"),minimum_notional=D("5"))
        report, ledger = cash.simulate(b,(1,0,1), terms)
        self.assertEqual(report["fills"],0)
        self.assertEqual([r["reason"] for r in ledger["rejections"]],
                         ["insufficient_balance","end_of_window_no_next_open"])
        report, ledger = cash.simulate(b,(1,0,0), replace(terms, quantity_step=D("0.00001")))
        self.assertEqual(ledger["rejections"][0]["reason"],"below_minimum_notional")
        self.assertEqual(report["equity"],"1")

    def test_future_poison_does_not_change_prefix_ledger(self):
        signals = (1,0,-1,0,0,1)
        prefix = tuple(bars(7,9,11,15,7,8))
        changed = (*prefix[:-1], replace(prefix[-1],open=100,close=101))
        _, a = cash.simulate(prefix,signals,cash.Terms())
        _, b = cash.simulate(changed,signals,cash.Terms())
        self.assertEqual(a["curve"][:-1],b["curve"][:-1])
        self.assertEqual(a["fills"],b["fills"])

    def test_closing_at_extreme_decline_respects_minimum_and_marks_inventory(self):
        market = tuple(bars(100,100,0.1))
        report, ledger = cash.simulate(market, (1,-1,0),
            cash.Terms(capital=D("100"), minimum_notional=D("5")))
        self.assertEqual((report["closed_trades"], report["fills"]),(0,1))
        self.assertEqual(ledger["rejections"][0]["reason"],"below_minimum_notional")
        self.assertGreater(D(report["open_units"]),0)
        self.assertLess(D(report["net_profit"]),0)


class CashReceipt(unittest.TestCase):
    def test_v2_persisted_with_causal_folds_and_bounded_ledgers(self):
        fixture = fixture_module.DeskAgentAblationTest()
        self.addCleanup(fixture.doCleanups)
        fixture.setUp()
        with self.assertRaises(BacktestCancelled):
            cash.run(fixture.lab, fixture.identity, cancelled=lambda: True)
        self.assertIsNone(cash.read(fixture.lab,fixture.identity))
        result = cash.run(fixture.lab, fixture.identity)
        lab = LocalLab(fixture.lab.root)
        self.assertEqual(result, cash.read(lab,fixture.identity))
        self.assertEqual(result, cash.run(lab,fixture.identity))
        self.assertEqual(result["schema"],cash.SCHEMA)
        self.assertFalse(result["paper_eligible"])
        self.assertTrue(all(fold["train_range"][1] <= fold["embargo_range"][0]
                         < fold["forward_range"][0] for fold in result["walk_forward"]))
        page = cash.ledger_page(lab,fixture.identity,"zero","curve")
        self.assertEqual(len(page["rows"]),32)
        self.assertEqual(page["total"],155)
        self.assertTrue(all(D(x["cash"]) >= 0 and D(x["units"]) >=0 for x in page["rows"]))
        with self.assertRaises(ValueError):
            cash.ledger_page(lab,fixture.identity,"zero","fills",0,33)
        digest=result["forward"][0]["ledger_sha256"]
        scores = cash.verify_quantstats_equity(lab,fixture.identity,"zero")
        try:
            profile = version("QuantStats") == "0.0.86"
        except PackageNotFoundError:
            profile = False
        if profile:
            self.assertIn(scores["status"], ("verified","mismatch"))
            self.assertEqual(scores["bars"],155)
            self.assertEqual(scores["reference"],"QuantStats 0.0.86")
            self.assertEqual(scores["source_sha256"],digest)
            self.assertEqual(scores["parity"]["max_drawdown"]["status"],"match")
            self.assertEqual(scores["scope"],"same_equity_metrics_only_not_execution_parity")
        else:
            self.assertEqual(scores["status"],"unavailable")
        (fixture.lab.root/digest).write_bytes(b"bad evidence")
        with self.assertRaises(ValueError):
            cash.ledger_page(lab,fixture.identity,"zero","fills")


class CashBridge(unittest.TestCase):
    def test_app_wire_separates_cash_from_original_and_recovers_cancel(self):
        from threading import Event
        from time import monotonic, sleep
        from unittest.mock import patch
        import desk_agent_bridge as bridge
        import test_desk_agent_bridge as fixture
        folder = Path(self.enterContext(TemporaryDirectory()))
        config, args = fixture.provision(folder)
        provider, classification = bridge._load_config(config)
        root = folder / "desk"
        entered = Event()

        def block(_lab, _intent, *, cancelled):
            entered.set()
            until = monotonic() + 4
            while monotonic() < until:
                if cancelled():
                    raise BacktestCancelled("paused")
                sleep(.02)
            raise AssertionError("pause was never delivered")

        def wait(owner, job, state):
            until = monotonic() + 9
            while monotonic() < until:
                status = owner.submit("cash_read", {"intent": job})
                if status["state"] == state:
                    return status
                if status["state"] == "failed":
                    self.fail(status["error"])
                sleep(.03)
            self.fail("cash worker did not reach " + state)

        with bridge.prepared(root, provider, classification) as owner:
            job = owner.submit("start", args)["intent"]
            previous = fixture.wait(owner, job)
            self.assertEqual(previous["state"], "complete")
            with patch.object(cash, "run", block):
                self.assertEqual(owner.submit("cash_start", {"intent": job})["state"],"running")
                self.assertTrue(entered.wait(2))
                owner.submit("cash_pause", {"intent": job})
                wait(owner, job, "paused")
                owner.worker.join(4)
            testcase = owner.submit("cash_read", {"intent": job})
            self.assertEqual(testcase["state"],"paused")
            self.assertEqual(previous, owner.submit("read", {"intent":job}))
        with bridge.prepared(root, provider, classification) as owner:
            self.assertEqual(owner.submit("cash_read", {"intent":job})["state"],"paused")
            owner.submit("cash_start", {"intent":job})
            complete = wait(owner, job, "complete")
            self.assertLess(len(canonical(complete).encode()), 32768)
            page = owner.submit("cash_ledger", {"intent":job,"arm":"zero","kind":"curve","offset":32,"limit":1})
            self.assertEqual((page["intent"],page["offset"],len(page["rows"])),(job,32,1))
            self.assertFalse(page["execution_allowed"])
            self.assertEqual(previous,owner.submit("read",{"intent":job}))
        with bridge.prepared(root, provider, classification) as owner:
            self.assertEqual(complete, owner.submit("cash_read", {"intent":job}))
            self.assertEqual(complete, owner.submit("cash_start", {"intent":job}))
            with self.assertRaisesRegex(bridge.BridgeError, "invalid_request"):
                owner.submit("cash_performance", {"intent": job, "arm": "zero"})
        with bridge.prepared(root, provider, classification, host_performance=True) as owner:
            digest = complete["cash_comparison"]["forward"][0]["ledger_sha256"]
            for bad in ({"intent": job, "arm": "unknown"},
                        {"intent": job, "arm": "zero", "path": "file"}):
                with self.assertRaisesRegex(bridge.BridgeError, "invalid_request"):
                    owner.submit("cash_performance", bad)
            request = {"intent": job, "arm": "zero"}
            first = owner.submit("cash_performance", request)
            self.assertEqual(first, owner.submit("cash_performance", request))
            self.assertEqual(first["ledger_sha256"], digest)
            self.assertEqual(first["experiment_sha256"],
                             complete["cash_comparison"]["experiment_sha256"])
            self.assertEqual(first["intent"], job)
            self.assertTrue(first["host_only"])
            self.assertTrue(all(first[key] is False for key in cash.FLAGS))
            try:
                installed = version("QuantStats") == "0.0.86"
            except PackageNotFoundError:
                installed = False
            if installed:
                self.assertIn(first["status"], ("verified", "mismatch"))
                self.assertEqual(first["source_sha256"], digest)
                self.assertEqual(first["bars"], complete["cash_comparison"]["forward"][0]["bars"])
                self.assertEqual(first["parity"]["max_drawdown"]["status"], "match")
            else:
                self.assertEqual(first["status"], "unavailable")
                self.assertNotIn("metrics", first)
            self.assertEqual(complete, owner.submit("cash_read", {"intent": job}))
            self.assertEqual(previous, owner.submit("read", {"intent": job}))


class PublicTape(unittest.TestCase):
    @unittest.skipUnless(os.getenv("TRADELAB_04D_PUBLIC_ARCHIVE"),"optional exact 04C public BTC archive")
    def test_reproduces_04c_venue_tape_with_new_cash_constraints(self):
        venue_sha="e7f2aaa5396a8062a57ab29ce9fab2d76b2c84ec58815d4ab7b3fe16f78c7118"
        path=Path(os.environ["TRADELAB_04D_PUBLIC_ARCHIVE"])
        self.assertEqual(sha256(path.read_bytes()).hexdigest(),venue_sha)
        url="https://data.binance.vision/data/spot/monthly/klines/BTCUSDT/1h/BTCUSDT-1h-2025-01.zip"
        with zipfile.ZipFile(path) as archive, TemporaryDirectory() as tmp:
            stage=Path(tmp)
            raw=archive.read("BTCUSDT-1h-2025-01.csv")
            (stage/"bars.csv").write_bytes(raw)
            (stage/"source.json").write_text(canonical({
                "provider":"binance","symbol":"BTCUSDT","timeframe":"1h","format":"binance_klines_csv",
                "timestamp_unit":"us","tick_size":"0.01","source_uri":url,
                "extracted_at":"2025-02-02T00:00:00+00:00","sha256":sha256(raw).hexdigest()
            }))
            lab=LocalLab(stage/"lab")
            data=lab.enqueue_development("b04d-public",stage/"bars.csv",stage/"source.json",930)
            strat=lab.strategy_registry().freeze("witness",'//@version=6\nstrategy("Witness")\n',{},
                 author="owner",engine_version="fixture")
            intent=lab.record_development_intent(strat["revision_sha256"],data)["experiment_sha256"]
            report=cash.run(lab,intent)
            self.assertEqual(report,cash.read(LocalLab(lab.root),intent))
            self.assertEqual(report["train_range"],[0,446])
            self.assertEqual(report["forward_range"],[451,744])
            window=report["forward"][0]
            self.assertGreater(window["fills"],1)
            for k in ("fills","closed","curve","rejections"):
                first=cash.ledger_page(lab,intent,"zero",k)
                result_rows=list(first["rows"])
                for n in range(32,first["total"],32):
                    result_rows += cash.ledger_page(lab,intent,"zero",k,n)["rows"]
                self.assertEqual(len(result_rows),first["total"])
                if k=="fills":
                    self.assertTrue(all(D(x["cash_after"])>=0 and D(x["units_after"])>=0 for x in result_rows))
            if dest:=os.getenv("TRADELAB_04D_CASH_WITNESS"):
                preserved={"source_zip_sha256":venue_sha,"source_uri":url,"report":report,
                           "ledgers":{arm["arm"]: json.loads(lab.get(arm["ledger_sha256"]))
                                      for arm in report["forward"]}}
                Path(dest).write_text(canonical(preserved)+"\n")
