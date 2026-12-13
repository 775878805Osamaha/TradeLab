import ast
import csv
from dataclasses import replace
from hashlib import sha256
import io
from pathlib import Path
import re
import unittest

from pine_runtime import Bar, PineRuntime
from preview_indicator_receipt import (
    COLUMNS, CORE_END, FIELDS, GROUPS, PROBE_SHA256, SESSION_PROBE_SHA256, Scope, compare,
)

PATH = Path(__file__).with_name("pine") / "conformance" / "preview_indicator_reference_stage48.pine"
T = 1764547200000
WIDTH = 60_000


def _csv(entries):
    f = io.StringIO()
    csv.writer(f).writerows(entries)
    return f.getvalue().encode()


class IndicatorReceiptTests(unittest.TestCase):
    def setUp(self):
        self.scope = Scope("TEST:CONTINUOUS", 1, T, T + 64*WIDTH, T + 96*WIDTH)
        self.feed = [(str(T + i*WIDTH), str(T + (i+1)*WIDTH), "10", "12", "8", "10", "2")
                     for i in range(96)]
        # Synthetic closed form for an all-flat close with constant range.
        outputs = "10|10|10|22|1|10|10|10|NaN|0|0|0|0|0|0|4|50|50|2|10"
        self.messages = ["|".join(("OMXPI48", "TEST:CONTINUOUS", "1", str(T),
                                   *self.feed[i][:2], str(i),
                                   "true" if i % 32 == 2 else "false",
                                   *self.feed[i][2:], outputs))
                         for i in range(64, 96)]

    def run_comparison(self, mode="synthetic_control", **overrides):
        if mode in ("synthetic_control", "operator_transcription"):
            raw = "\n".join(self.messages).encode()
        elif mode == "exported_logs_csv":
            raw = _csv((("Date", "Message"), *(("display time", row) for row in self.messages)))
        args = dict(scope=self.scope, raw_logs=raw, bars=_csv((COLUMNS, *self.feed)),
                    probe=PATH.read_bytes(), mode=mode)
        args.update(overrides)
        args.setdefault("logs_sha256", sha256(args["raw_logs"]).hexdigest())
        args.setdefault("bars_sha256", sha256(args["bars"]).hexdigest())
        return compare(**args)

    def test_closed_form_control_matches_each_plot_without_native_claim(self):
        for mode in ("synthetic_control", "exported_logs_csv"):
            r = self.run_comparison(mode)
            self.assertTrue(r["matches"])
            self.assertFalse(r["provenance_attested"])
            self.assertFalse(r["tradingview_equivalence_qualified"])
            self.assertEqual(r["sha256"]["probe"], PROBE_SHA256)
            self.assertEqual(r["matched_by_field"], dict.fromkeys(FIELDS, 32))
            self.assertEqual(r["group_matches"], dict.fromkeys(GROUPS, True))

    def mutate(self, row, col, value):
        parts = self.messages[row].split("|")
        parts[col] = value
        return "|".join(parts)

    def test_mask_and_numeric_mismatches_not_hidden_by_other_plots(self):
        self.messages[0] = self.mutate(0, 13 + FIELDS.index("RSI14"), "50")
        self.messages[3] = self.mutate(3, 13 + FIELDS.index("MACD"), "0.001")
        r = self.run_comparison()
        self.assertFalse(r["matches"])
        self.assertFalse(r["group_matches"]["RSI"])
        self.assertFalse(r["group_matches"]["MACD"])
        self.assertTrue(r["group_matches"]["WMA"])
        self.assertEqual(r["first_divergence"]["kind"], "na-mask")
        self.assertEqual(r["divergent_by_field"]["MACD"], 1)

    def test_source_hashes_origin_and_na_ohlcv_fail_closed(self):
        for values in (dict(logs_sha256="0"*64), dict(bars_sha256="0"*64),
                       dict(probe=PATH.read_bytes() + b"\n")):
            with self.subTest(values=tuple(values)), self.assertRaisesRegex(ValueError, "SHA-256"):
                self.run_comparison(**values)
        for replacement in ((1, "TEST:OTHER"), (2, "5"), (3, str(T-WIDTH)),
                            (6, "63"), (7, "true"), (9, "12.125"), (12, "NaN")):
            column, data = replacement
            keep = self.messages[0]
            self.messages[0] = self.mutate(0, column, data)
            try:
                with self.subTest(column=column), self.assertRaises(ValueError):
                    self.run_comparison()
            finally:
                self.messages[0] = keep
        with self.assertRaisesRegex(ValueError, "warmup"):
            replace(self.scope, first_loaded_ms=T + WIDTH)

    def test_missing_extra_duplicate_or_reordered_coverage_is_rejected(self):
        base = self.messages.copy()
        for bad in (base[:-1], base + base[-1:], base[:9] + base[8:],
                    base[:2] + [base[3], base[2]] + base[4:]):
            self.messages = bad
            with self.assertRaises(ValueError):
                self.run_comparison()
        self.messages = base
        for bad in (self.feed[1:], self.feed[:20] + self.feed[21:], self.feed[:-1]):
            with self.assertRaises(ValueError):
                self.run_comparison(bars=_csv((COLUMNS, *bad)))


class SessionIndicatorReceiptTests(IndicatorReceiptTests):
    def setUp(self):
        width = 60 * WIDTH
        self.scope = Scope("BINANCE:BTCUSDT", 60, T, T + 64*width, T + 96*width)
        self.feed = [(str(T + i*width), str(T + (i+1)*width), "10", "13", "9", "10",
                      "0" if i == 72 else "2") for i in range(96)]
        self.messages = []
        for i in range(64, 96):
            # Flat close, range=4, hlc3=32/3; when the first new-day bar has zero
            # volume the old day's accumulation must not leak across midnight.
            v = self.feed[i][-1]
            vwap = "NaN" if i == 72 else "10.6666666667"
            outputs = ("10", "10", "10", "23", "1", "10", "10", "10", "NaN",
                       "0", "0", "0", "0", "0", "0", "4", "25", "25", v, "10", vwap)
            self.messages.append("|".join(("OMXPI51", "BINANCE:BTCUSDT", "60", str(T),
                                           *self.feed[i][:2], str(i),
                                           "true" if i % 32 == 2 else "false",
                                           *self.feed[i][2:], *outputs,
                                           "true" if i == 72 else "false", vwap, "true", "Etc/UTC")))

    def run_comparison(self, mode="synthetic_control", **overrides):
        return super().run_comparison(
            mode, **(dict(probe=PATH.with_name("preview_indicator_reference_stage51.pine").read_bytes())
                     | overrides))

    def test_closed_form_control_matches_each_plot_without_native_claim(self):
        for mode in ("synthetic_control", "exported_logs_csv", "operator_transcription"):
            r = self.run_comparison(mode)
            self.assertTrue(r["matches"], r["first_divergence"])
            self.assertEqual(r["sha256"]["probe"], SESSION_PROBE_SHA256)
            self.assertEqual(r["matched_by_field"], dict.fromkeys(
                (*FIELDS, "UtcDailyVWAP", "TradingViewDefaultSessionVWAP"), 32))
            self.assertTrue(r["group_matches"]["continuous UTC session VWAP"])
            self.assertFalse(r["provenance_attested"])
            self.assertFalse(r["tradingview_equivalence_qualified"])

    def test_session_missing_or_wrong_anchor_chart_timezone_and_non_crossing_fail_closed(self):
        original = self.messages[72-64]
        for column, data in ((-4, "false"), (-2, "false"), (-1, "America/New_York")):
            self.messages[8] = self.mutate(8, column, data)
            with self.subTest(column=column), self.assertRaisesRegex(ValueError, "anchor"):
                self.run_comparison()
            self.messages[8] = original
        with self.assertRaisesRegex(ValueError, "BINANCE:BTCUSDT"):
            self.run_comparison(scope=replace(self.scope, symbol="TEST:OTHER"))
        scope = Scope("BINANCE:BTCUSDT", 60, T, T + 48*60*WIDTH + 23*60*WIDTH,
                      T + 103*60*WIDTH)
        with self.assertRaisesRegex(ValueError, "midnight"):
            self.run_comparison(scope=scope)

    def test_previous_session_must_not_leak_and_native_default_compared_separately(self):
        self.messages[8] = self.mutate(8, -3, "10.6666666667")
        r = self.run_comparison()
        self.assertFalse(r["group_matches"]["continuous UTC session VWAP"])
        self.assertTrue(r["group_matches"]["explicit-anchor VWAP"])
        self.assertEqual(r["first_divergence"]["field"], "TradingViewDefaultSessionVWAP")
        self.assertEqual(r["first_divergence"]["kind"], "na-mask")

    def test_source_hashes_origin_and_na_ohlcv_fail_closed(self):
        # Parent includes Stage48-specific origin/timeframe assumptions.
        for delta in (dict(logs_sha256="0"*64), dict(bars_sha256="0"*64),
                      dict(probe=PATH.with_name("preview_indicator_reference_stage51.pine").read_bytes()+b"\n")):
            with self.assertRaisesRegex(ValueError, "SHA-256"):
                self.run_comparison(**delta)


class AppDefaultAlignmentTests(unittest.TestCase):
    def test_committed_catalog_defaults_equal_observer_on_varied_closed_bars(self):
        catalog = PATH.parents[3] / "flutter_app/lib/engineering_preview/preview34_indicator_library.dart"
        text = catalog.read_text()
        core = PATH.read_text().partition(CORE_END)[0]
        reference = PineRuntime(core)
        fields = {
            "ema": ("EMA20",), "sma": ("SMA20",), "wma": ("WMA20",),
            "supertrend": ("Supertrend",), "bb": ("BBBasis", "BBUpper", "BBLower"),
            "rsi": ("RSI14",), "macd": ("MACD", "MACDSignal", "MACDHistogram"),
            "adx": ("ADX",), "dmi": ("DIPlus", "DIMinus", "ADX"), "atr": ("ATR14",),
            "stochastic": ("StochasticK", "StochasticD"), "volume": ("Volume",),
        }
        programs = {}
        for name, outputs in fields.items():
            start = text.index(f"'{name}',")
            end = text.index("  Preview34Indicator(", start)
            fragment = text[start:end]
            literals = re.search(r"\sbody:\s*((?:'(?:[^'\\]|\\.)*'\s*)+)", fragment).group(1)
            source = "".join(ast.literal_eval(s) for s in re.findall(r"'(?:[^'\\]|\\.)*'", literals))
            programs[name] = (PineRuntime(f'//@version=6\nindicator("{name}")\n{source}'), outputs)
        for i in range(160):
            # A deterministic series with both slope and reversals, not market data.
            c = 100.0 + i * .12 + (i * 17) % 23
            bar = Bar(T+i*WIDTH, T+(i+1)*WIDTH, c, c+3, c-2, c, (i*3)%31)
            expected = dict(reference.step(bar).plots)
            for name, (program, outputs) in programs.items():
                actual = tuple(value for _, value in program.step(bar).plots)
                self.assertEqual(actual, tuple(expected[key] for key in outputs), (name, i))


if __name__ == "__main__":
    unittest.main()
