from decimal import Decimal as D
import unittest

from ict_htf_context_probe import STEP
from ict_native_htf_parity import (HOUR, audit_historical_receipt, compare_historical,
                                   normalize_feed_receipt)
from ict_replay_developing import PriceBar


def px(t, width, high, low):
    opening = (D(high) + D(low)) / 2
    return PriceBar(t, t + width, (opening, D(high), D(low), opening))


def native(start, release=False, first=0, flags="true,false,true"):
    # Fixture hand-authored from the two known price grids, not runtime output.
    old = "0,12,8"
    now = f"{HOUR},22,18"
    na = "NaN,NaN,NaN"
    return (
        f"OMXHTF1|reload|BINANCE:BTCUSDT|BINANCE:ETHUSDT|5|{first}|"
        f"{start}|{start+STEP}|1|{flags}|{now}|{now if release else old}|"
        f"{now if start == HOUR else na}|{now if release else na}|{old}|"
        f"{start},22,18"
    )


class NativeHtfParityTest(unittest.TestCase):
    def setUp(self):
        self.chart = [px(t, STEP, 119, 100) for t in range(0, 2 * HOUR, STEP)]
        self.child = [px(t, STEP, 12 if t < HOUR else 22, 8 if t < HOUR else 18)
                      for t in range(0, 2 * HOUR, STEP)]
        self.sealed = [px(0, HOUR, 12, 8), px(HOUR, HOUR, 22, 18)]
        self.start = HOUR
        self.end = HOUR + 2 * STEP
        self.obs = [native(self.start), native(self.start + STEP)]

    def compare(self, obs=None, require=True):
        return compare_historical(self.obs if obs is None else obs, self.chart,
                                  self.child, self.sealed, start=self.start, end=self.end,
                                  require_native_first_loaded=require)

    def test_exact_both_gap_modes(self):
        r = self.compare()
        self.assertEqual(r["request_tuples"], 12)
        self.assertEqual(r["differences_by_query"], {})
        self.assertEqual(r["native_missing_counts"],
                         {"gaps_on_lookahead_on": 1, "gaps_on_lookahead_off": 2})
        self.assertTrue(r["matched_warmup"])
        self.assertFalse(r["native_replay_verified"])

    def test_confirmed_release_time(self):
        self.start, self.end = 2 * HOUR - STEP, 2 * HOUR
        self.obs = [native(self.start, release=True)]
        self.assertEqual(self.compare()["differences_by_query"], {})

    def test_first_difference_and_no_fabricated_grid(self):
        altered = self.obs.copy()
        altered[0] = altered[0].replace(f"|{HOUR},22,18|0,12,8|", f"|{HOUR},23,18|0,12,8|", 1)
        r = self.compare(altered)
        self.assertEqual(r["first_difference"][:2], (self.start, "lookahead_on"))
        self.assertEqual(r["differences_by_query"], {"lookahead_on": 1})
        with self.assertRaisesRegex(ValueError, "incomplete"):
            self.compare(altered[:1])
        self.chart = self.chart[3:]
        with self.assertRaisesRegex(ValueError, "warm-up"):
            self.compare()
        self.assertFalse(self.compare(require=False)["matched_warmup"])

    def test_corrupt_pair_feed_and_unverified_mode_rejected(self):
        with self.assertRaisesRegex(ValueError, "not a confirmed historical"):
            self.compare([native(self.start, flags="false,true,true"), self.obs[1]])
        self.sealed[-1] = px(HOUR, HOUR, 22, 17)
        with self.assertRaisesRegex(ValueError, "differs from aggregate"):
            self.compare()

    def test_native_export_invariants_without_a_local_baseline(self):
        msgs = [native(t, release=t + STEP == 2 * HOUR)
                for t in range(HOUR, 2 * HOUR, STEP)]
        r = audit_historical_receipt(msgs, start=HOUR, end=2 * HOUR)
        self.assertEqual(r["clock_mismatches"], {})
        self.assertEqual(r["complete_export_hours"], 1)
        self.assertEqual(r["range_checks"]["lookahead_on"], 12)
        self.assertEqual(r["range_checks"]["lookahead_off"], 1)
        self.assertFalse(r["tradelab_parity_verified"])
        msgs[0] = msgs[0].replace(f"|{HOUR},22,18|0,12,8|", f"|{HOUR},23,18|0,12,8|", 1)
        r = audit_historical_receipt(msgs, start=HOUR, end=2 * HOUR)
        self.assertEqual(r["range_mismatches"], {"lookahead_on": 1})

    def test_normalizes_market_only_capture_without_rewriting_decimals(self):
        def envelope(t, parent):
            child = f"{t},{t+STEP},1.0010,2,1,2,3.0100"
            return t, f"TL10FEED|{child}|{child}|{parent}"

        missing = "NaN," * 6 + "NaN"
        rows = [envelope(t, missing) for t in range(0, HOUR - STEP, STEP)]
        rows.append(envelope(HOUR - STEP, f"0,{HOUR},1,2,1,2,15"))
        btc, eth, hourly = normalize_feed_receipt(rows)
        self.assertEqual((len(btc), len(eth), len(hourly)), (12, 12, 1))
        self.assertEqual(btc[0][2], "1.0010")
        with self.assertRaisesRegex(ValueError, "missing"):
            normalize_feed_receipt(rows[:-1] + [envelope(HOUR - STEP, missing)])
