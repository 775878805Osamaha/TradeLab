from dataclasses import replace
from datetime import datetime, timedelta, timezone
import csv
from hashlib import sha256
from fractions import Fraction
from importlib.util import find_spec
import json
from pathlib import Path
from types import SimpleNamespace
import random
import subprocess
import sys
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch

from desk_portfolio import PortfolioInput, _drawdown_episode, _empirical_tail_loss, _variance_attribution, run_diagnostic
from portfolio_research import AllocationBlocked


def make_sample(root, symbol, seed, n=400, offset=0, tail_seed=None):
    """Deterministic test fixture only; not performance evidence."""
    rng = random.Random(seed)
    path = root / (symbol + ".csv")
    price = 100.
    with path.open("x", newline="") as f:
        w = csv.writer(f)
        for i in range(n):
            opened = 1735689600000 + (i + offset) * 60_000
            if i == 300 and tail_seed is not None:
                rng = random.Random(tail_seed)
            close = price * (1 + rng.uniform(-.008, .008))
            w.writerow([opened, price, max(price, close)*1.001, min(price, close)*.999,
                        close, 10, opened+59999, 1000, 2, 10, 1000, 0])
            price = close
    source_sha = sha256(path.read_bytes()).hexdigest()
    meta = root / (symbol + ".json")
    meta.write_text(json.dumps({"provider":"binance","symbol":symbol,"timeframe":"1m",
        "format":"binance_klines_csv","timestamp_unit":"ms","sha256":source_sha,
        "extracted_at":datetime(2025,2,1,tzinfo=timezone.utc).isoformat()}))
    return PortfolioInput(path,meta,source_sha,sha256(meta.read_bytes()).hexdigest())


class DeskPortfolioTests(unittest.TestCase):
    def test_study_budget_and_malformed_pins_reject_before_opening_inputs(self):
        missing = Path("not-opened.csv")
        source = PortfolioInput(missing, missing, "a" * 64, "b" * 64)
        other = replace(source, csv_sha256="c" * 64)
        with patch("desk_portfolio.load_dataset", side_effect=AssertionError("read before preflight")):
            for length in (-1, True, 100, 500.0, float("inf"), 125_002):
                with self.subTest(length=length), self.assertRaisesRegex(
                        AllocationBlocked, "study length|row budget"):
                    run_diagnostic(source, [other], study_bars=length, benchmark_only=True)
            for bad_pin in ("x" * 64, "A" * 64, "", None):
                with self.subTest(pin=bad_pin), self.assertRaisesRegex(
                        AllocationBlocked, "exact development pins"):
                    run_diagnostic(source, [replace(other, manifest_sha256=bad_pin)],
                                   study_bars=500, benchmark_only=True)

    def test_existing_short_standalone_partition_is_still_admitted(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a = make_sample(root, "BTCUSDT", 1, n=120)
            b = make_sample(root, "ETHUSDT", 2, n=120)
            report = run_diagnostic(a, [b], study_bars=150, benchmark_only=True)
            self.assertEqual((report["train"]["bars"],
                              report["evaluation"]["benchmark"]["bars"]), (90, 30))

    def test_future_development_candles_cannot_change_training_risk(self):
        # Both variants use the actual admitted CSV loader and simulator.
        # They have identical closed bars through the cutoff, and a different
        # final 100-bar development validation slice. Neither has holdout data.
        with TemporaryDirectory() as temp:
            first, altered = Path(temp) / "baseline", Path(temp) / "perturbed"
            first.mkdir()
            altered.mkdir()
            args = {"study_bars": 500, "benchmark_only": True,
                    "risk_attribution": True, "historical_tail": True}
            a = [make_sample(first, "BTCUSDT", 1), make_sample(first, "ETHUSDT", 2)]
            b = [make_sample(altered, "BTCUSDT", 1, tail_seed=71),
                 make_sample(altered, "ETHUSDT", 2, tail_seed=83)]
            for original, variant in zip(a, b, strict=True):
                original_rows = original.csv.read_bytes().splitlines()
                variant_rows = variant.csv.read_bytes().splitlines()
                self.assertEqual(original_rows[:300], variant_rows[:300])
                self.assertNotEqual(original_rows[300:], variant_rows[300:])
                self.assertNotEqual(original.csv_sha256, variant.csv_sha256)
            r = run_diagnostic(a[0], a[1:], **args)
            changed = run_diagnostic(b[0], b[1:], **args)
            self.assertEqual(r["train"], changed["train"])
            self.assertEqual(r["train_correlation"], changed["train_correlation"])
            self.assertEqual(r["variance_attribution"]["training"],
                             changed["variance_attribution"]["training"])
            self.assertEqual([s["weight"] for s in r["allocations"]],
                             [s["weight"] for s in changed["allocations"]])
            self.assertNotEqual(r["evaluation"]["benchmark"]["returns_sha256"],
                                changed["evaluation"]["benchmark"]["returns_sha256"])
            for report in (r, changed):
                self.assertEqual((report["train"]["bars"],
                                  report["evaluation"]["benchmark"]["bars"]), (300, 100))
                self.assertFalse(report["final_holdout_used"] or report["execution_allowed"]
                                 or report["risk_approval"] or report["evaluation"]["weights_refit"])

    def test_tail_fractional_empirical_mass_matches_independent_exact_oracle(self):
        for n in range(100, 201):
            with self.subTest(n=n):
                # CDF via counts and ES via interval intersection on exact
                # probability mass, independent of production heap ranks.
                observed = [Fraction((i * 37 % n) - n // 2, 1000) for i in range(n)]
                threshold = Fraction(19, 20)
                var = next(loss for i, loss in enumerate(sorted(observed), 1)
                           if Fraction(i, n) >= threshold)
                es = sum(
                    loss * max(Fraction(0), Fraction(i, n) -
                               max(threshold, Fraction(i - 1, n)))
                    for i, loss in enumerate(sorted(observed), 1)
                ) / (1 - threshold)
                measured = _empirical_tail_loss([-float(loss) for loss in observed])
                self.assertEqual(measured["availability"], "measured")
                self.assertAlmostEqual(measured["var_loss_per_bar"], float(var), places=14)
                self.assertAlmostEqual(measured["expected_shortfall_loss_per_bar"], float(es), places=14)
                self.assertEqual(measured["boundary_weight_twentieths"], n % 20)

    def test_runtime_tail_requires_explicit_benchmark_before_writing(self):
        from desk_runtime import development_cycle
        with TemporaryDirectory() as temp:
            root = Path(temp) / "no-side-effect"
            with self.assertRaisesRegex(AllocationBlocked, "explicit portfolio benchmark"):
                development_cycle(Path("not-read"), Path("not-read"), root,
                                  approved_sha256="0" * 64, approved_manifest_sha256="0" * 64,
                                  study_bars=500, portfolio_historical_tail=True)
            self.assertFalse(root.exists())

    def test_tail_unknown_and_signed_gain_are_not_coerced_to_zero(self):
        few = _empirical_tail_loss([0.] * 99)
        self.assertEqual(few["availability"], "insufficient_tail_observations")
        self.assertIsNone(few["var_loss_per_bar"])
        self.assertIsNone(few["expected_shortfall_loss_per_bar"])
        flat = _empirical_tail_loss([0.] * 100)
        self.assertEqual((flat["availability"], flat["var_loss_per_bar"]), ("measured", 0.0))
        self.assertEqual(flat["expected_shortfall_loss_per_bar"], 0)
        gain = _empirical_tail_loss([.01] * 103)
        self.assertAlmostEqual(gain["var_loss_per_bar"], -.01)
        self.assertAlmostEqual(gain["expected_shortfall_loss_per_bar"], -.01)
        for bad in (float("nan"), float("inf"), True, None, -1, 10 ** 400):
            with self.subTest(bad=bad), self.assertRaises(AllocationBlocked):
                _empirical_tail_loss([0.] * 100 + [bad])
        with self.assertRaises(AllocationBlocked):
            _empirical_tail_loss([])

    def test_tail_cli_reuses_distinct_windows_and_exact_existing_result_hashes(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a, b = make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)
            default = run_diagnostic(a, [b], study_bars=500, benchmark_only=True)
            command = [sys.executable, str(Path(__file__).with_name("desk_portfolio.py")),
                       "--study-bars", "500", "--historical-tail"]
            for source in (a, b):
                command.extend(["--source", str(source.csv), str(source.manifest),
                                source.csv_sha256, source.manifest_sha256])
            a_out, b_out = root / "one.json", root / "two.json"
            first = [*command, "--output", str(a_out)]
            wire = json.loads(subprocess.check_output(first))
            subprocess.check_output([*command, "--output", str(b_out)])
            body = a_out.read_bytes()
            self.assertEqual(body, b_out.read_bytes())
            self.assertEqual(sha256(body).hexdigest(), wire["sha256"])
            report = json.loads(body)
            self.assertFalse(report["historical_loss_tail_method"]["risk_or_execution_authority"])
            report.pop("historical_loss_tail_method")
            train = report["train"].pop("historical_loss_tail")
            evaluation = report["evaluation"]["benchmark"].pop("historical_loss_tail")
            self.assertEqual((train["bars"], train["full_tail_observations"]), (300, 15))
            self.assertEqual((evaluation["bars"], evaluation["full_tail_observations"]), (100, 5))
            self.assertEqual(report, default)
            self.assertLess(report["train"]["end_close"], report["evaluation"]["benchmark"]["start_close"])
            self.assertFalse(report["final_holdout_used"] or report["execution_allowed"] or report["risk_approval"])
            self.assertNotEqual(subprocess.run(first, capture_output=True).returncode, 0)
            self.assertEqual(a_out.read_bytes(), body)
            with self.assertRaisesRegex(AllocationBlocked, "requires fixed equal weights"):
                run_diagnostic(a, [b], study_bars=500, historical_tail=True)

    def test_variance_attribution_allows_hedges_and_never_invents_shares(self):
        grid = [datetime(2025, 1, 1, tzinfo=timezone.utc) + timedelta(minutes=i)
                for i in range(4)]
        def sleeve(name, values):
            return SimpleNamespace(strategy_id=name, strategy_revision_sha256=name * 64,
                                   returns=values)
        first = sleeve("a", (.06, -.06, .06, -.06))
        hedge = sleeve("b", (-.02, .02, -.02, .02))
        report = _variance_attribution([first, hedge], grid, 0, 4)
        self.assertAlmostEqual(report["variance_per_bar"], 4 * .02 ** 2 / 3)
        self.assertAlmostEqual(report["sleeves"][0]["variance_share"], 1.5)
        self.assertAlmostEqual(report["sleeves"][1]["variance_share"], -.5)
        mirrored = sleeve("b", tuple(-x for x in first.returns))
        flat = _variance_attribution([first, mirrored], grid, 0, 4)
        self.assertEqual(flat["variance_per_bar"], 0)
        self.assertEqual([row["variance_share"] for row in flat["sleeves"]], [None, None])

    def test_drawdown_tracks_hedges_recovery_and_new_lower_trough(self):
        grid = [datetime(2025, 1, 1, tzinfo=timezone.utc) + timedelta(minutes=i)
                for i in range(6)]
        a, b = [-.3, -.3, .6, -.6, -.6, .01], [.1, .1, .6, .1, .1, .01]
        rows = [(x+y)/2 for x, y in zip(a, b)]
        first = _drawdown_episode(rows[:3], [a[:3], b[:3]], grid[:3])
        self.assertTrue(first["peak_is_initial_capital"])
        self.assertEqual(first["recovery_bars_from_trough"], 1)
        self.assertAlmostEqual(first["loss"], .19)
        self.assertAlmostEqual(first["loss_contributions_in_sleeve_order"][1], -.095)
        later = _drawdown_episode(rows, [a, b], grid)
        self.assertEqual(later["peak_close"], grid[2].isoformat())
        self.assertEqual(later["trough_close"], grid[4].isoformat())
        self.assertTrue(later["unrecovered_at_window_end"])
        self.assertIsNone(later["recovery_close"])
        self.assertAlmostEqual(later["loss"], .4375)
        self.assertIsNone(_drawdown_episode([0., .2], [[0., .2]], grid[:2]))

    def test_attribution_cli_binds_separate_windows_and_exact_bytes(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            inputs = [make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)]
            command = [sys.executable, str(Path(__file__).with_name("desk_portfolio.py")),
                       "--study-bars", "500", "--risk-attribution"]
            for source in inputs:
                command.extend(["--source", str(source.csv), str(source.manifest),
                                source.csv_sha256, source.manifest_sha256])
            bodies = []
            for name in ("a.json", "b.json"):
                route = root / name
                wire = json.loads(subprocess.check_output([*command, "--output", str(route)]))
                bodies.append(route.read_bytes())
                self.assertEqual(wire["sha256"], sha256(bodies[-1]).hexdigest())
            self.assertEqual(*bodies)
            report = json.loads(bodies[0])
            attribution = report.pop("variance_attribution")
            self.assertEqual(report, run_diagnostic(inputs[0], inputs[1:],
                                                    study_bars=500, benchmark_only=True))
            for window, benchmark in ((attribution["training"], report["train"]),
                                      (attribution["evaluation"], report["evaluation"]["benchmark"])):
                episode = window["deepest_drawdown"]
                self.assertAlmostEqual(episode["loss"] if episode else 0, benchmark["max_drawdown"])
                if episode:
                    self.assertAlmostEqual(sum(episode["loss_contributions_in_sleeve_order"]), episode["loss"])
                self.assertEqual(window["bars"], benchmark["bars"])
                self.assertEqual(window["portfolio_returns_sha256"], benchmark["returns_sha256"])
                self.assertEqual(window["start_close"], benchmark["start_close"])
                self.assertEqual(window["end_close"], benchmark["end_close"])
                self.assertAlmostEqual(sum(row["variance_contribution"] for row in window["sleeves"]),
                                       benchmark["stddev_per_bar"] ** 2)
            self.assertLess(attribution["training"]["end_close"], attribution["evaluation"]["start_close"])
            self.assertFalse(report["risk_approval"])
            with self.assertRaisesRegex(AllocationBlocked, "fixed equal weights"):
                run_diagnostic(inputs[0], inputs[1:], study_bars=500, risk_attribution=True)

    def test_owner_pins_and_exact_partition_required(self):
        with TemporaryDirectory() as temp:
            root=Path(temp)
            a=make_sample(root,"BTCUSDT",1)
            b=make_sample(root,"ETHUSDT",2)
            c=make_sample(root,"SOLUSDT",3,n=401)
            with self.assertRaisesRegex(AllocationBlocked,"owner-pinned"):
                run_diagnostic(a, [], study_bars=500)
            with self.assertRaisesRegex(AllocationBlocked,"pinned"):
                run_diagnostic(a, [replace(b, manifest_sha256="0"*64)], study_bars=500)
            with self.assertRaisesRegex(AllocationBlocked,"pinned"):
                run_diagnostic(a, [c], study_bars=500)

    def test_solver_free_benchmark_matches_bound_development_windows(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a, b = make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)
            direct = run_diagnostic(a, [b], study_bars=500, benchmark_only=True)
            self.assertEqual(direct["train"]["bars"], 300)
            self.assertEqual(direct["evaluation"]["benchmark"]["bars"], 100)
            self.assertEqual([x["weight"] for x in direct["allocations"]], [.5, .5])
            self.assertGreater(direct["evaluation"]["benchmark"]["stddev_per_bar"], 0)
            self.assertFalse(direct["risk_approval"])
            self.assertFalse(direct["execution_allowed"])
            self.assertFalse(direct["final_holdout_used"])
            self.assertFalse(direct["evaluation"]["weights_refit"])
    def test_benchmark_cli_standalone_writes_exact_digest_and_refuses_overwrite(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a, b = make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)
            out = root / "benchmark.json"
            cmd = [sys.executable, str(Path(__file__).with_name("desk_portfolio.py")),
                   "--study-bars", "500", "--output", str(out)]
            for source in (a,b):
                cmd.extend(["--source", str(source.csv), str(source.manifest),
                            source.csv_sha256, source.manifest_sha256])
            result = subprocess.run(cmd, check=True, capture_output=True)
            body = out.read_bytes()
            self.assertEqual(json.loads(result.stdout)["sha256"], sha256(body).hexdigest())
            self.assertEqual(json.loads(body), run_diagnostic(a, [b], study_bars=500, benchmark_only=True))
            self.assertNotEqual(subprocess.run(cmd, capture_output=True).returncode, 0)
            self.assertEqual(out.read_bytes(), body)

    @unittest.skipUnless(find_spec("duckdb") and find_spec("talib"), "optional desk dependencies absent")
    def test_solver_free_cli_persists_benchmark_and_binds_audit(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a, b = make_sample(root, "BTCUSDT", 1), make_sample(root, "ETHUSDT", 2)
            for include_tail in (False, True):
                with self.subTest(include_tail=include_tail):
                    direct = run_diagnostic(a, [b], study_bars=500, benchmark_only=True,
                                            historical_tail=include_tail)
                    result = root / ("report-tail" if include_tail else "report-base")
                    flags = ["--portfolio-historical-tail"] if include_tail else []
                    subprocess.run([sys.executable, str(Path(__file__).with_name("desk_runtime.py")),
                        str(a.csv), str(a.manifest), str(result), "--source-sha256", a.csv_sha256,
                        "--manifest-sha256", a.manifest_sha256, "--study-bars", "500",
                        "--portfolio-benchmark-only", "--portfolio-source", str(b.csv),
                        str(b.manifest), b.csv_sha256, b.manifest_sha256, *flags], check=True,
                        capture_output=True)
                    body = (result / "portfolio.json").read_bytes()
                    observed = json.loads(body)
                    self.assertEqual(observed, direct)
                    self.assertIs("historical_loss_tail_method" in observed, include_tail)
                    self.assertIs("historical_loss_tail" in observed["train"], include_tail)
                    self.assertIs("historical_loss_tail" in observed["evaluation"]["benchmark"],
                                  include_tail)
                    audit = [json.loads(x) for x in (result / "audit.jsonl").read_text().splitlines()]
                    event = next(x for x in audit if x["role"] == "portfolio_manager")
                    self.assertEqual(event["state"], "executed")
                    self.assertEqual(event["result"]["allocation_mode"], "equal_weight_reference_only")
                    self.assertEqual(event["result"]["result_sha256"], sha256(body).hexdigest())

    def test_solver_free_benchmark_rejects_off_grid_and_duplicates(self):
        with TemporaryDirectory() as temp:
            root = Path(temp)
            a = make_sample(root, "BTCUSDT", 1)
            b = make_sample(root, "ETHUSDT", 2, offset=1)
            with self.assertRaisesRegex(AllocationBlocked, "close grid"):
                run_diagnostic(a, [b], study_bars=500, benchmark_only=True)
            with self.assertRaisesRegex(AllocationBlocked, "duplicate"):
                run_diagnostic(a, [a], study_bars=500, benchmark_only=True)

    @unittest.skipUnless(find_spec("skfolio"),"optional skfolio absent")
    def test_same_train_validation_partition_and_no_permissions(self):
        with TemporaryDirectory() as temp:
            root=Path(temp)
            a=make_sample(root,"BTCUSDT",1)
            b=make_sample(root,"ETHUSDT",2)
            r=run_diagnostic(a,[b],study_bars=500)
            self.assertEqual((r["train"]["bars"],r["evaluation"]["optimized"]["bars"]),(300,100))
            self.assertFalse(r["execution_allowed"])
            self.assertFalse(r["risk_approval"])
            self.assertFalse(r["final_holdout_used"])
            self.assertEqual({x["data_sha256"] for x in r["allocations"]}, {a.csv_sha256,b.csv_sha256})
            c=make_sample(root,"SOLUSDT",3,offset=1)
            with self.assertRaisesRegex(AllocationBlocked,"close grid"):
                run_diagnostic(a,[c],study_bars=500)
