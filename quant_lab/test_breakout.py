"""Synthetic fixtures verify mechanics only; they are not market evidence."""

from dataclasses import replace
from datetime import datetime, timedelta, timezone
from decimal import Decimal
import unittest

from breakout import BreakoutConfig, MinuteBar, ablate, evaluate

T0 = datetime(2025, 1, 1, tzinfo=timezone.utc)
MINUTE = timedelta(minutes=1)
CONFIG = BreakoutConfig(lookback=3, opposition_lookback=20)


def bar(index, c="100", v="10", *, high=None, low=None):
    c = Decimal(c)
    return MinuteBar(T0 + index * MINUTE, c,
                     Decimal(high) if high else c+1,
                     Decimal(low) if low else c-1,
                     c, Decimal(v))


def fixture(last=25):
    a = [bar(i) for i in range(last)]
    a[4] = bar(4, high="110", low="90")
    b = [bar(i) for i in range(last)]
    return a, b


def evaluate_test(a, b, **kwargs):
    return evaluate(a, b, as_of=T0+len(a)*MINUTE, config=CONFIG, **kwargs)


class BreakoutTest(unittest.TestCase):
    def test_third_strict_close_uses_frozen_level_and_prior_target(self):
        a, b = fixture()
        a[22:] = [bar(22, "102"), bar(23, "103"), bar(24, "104", "26")]
        result = evaluate_test(a, b)
        self.assertEqual(len(result), 1)
        s, = result
        self.assertEqual(s.side, "long")
        self.assertEqual(s.confirmation, "three_closes")
        self.assertEqual(s.decision_at, T0+25*MINUTE)
        self.assertEqual((s.stop, s.target), (Decimal("101"), Decimal("109.945")))
        self.assertEqual(s.volume_multiple, Decimal("2.6"))
        self.assertEqual(evaluate_test(a[:23], b[:23]), ())
        self.assertEqual(evaluate_test(a[:24], b[:24]), ())

    def test_two_closes_or_equal_level_cannot_confirm(self):
        a, b = fixture()
        a[22:] = [bar(22, "101"), bar(23, "103"), bar(24, "104", "26")]
        self.assertEqual(evaluate_test(a,b), ())

    def test_exact_5x_early_confirmation_uses_only_prior_volume(self):
        a, b = fixture(23)
        a[22] = bar(22, "102", "50")
        s, = evaluate_test(a,b)
        self.assertEqual(s.confirmation, "one_close_5x")
        self.assertEqual(s.volume_multiple, Decimal(5))
        a[22] = bar(22, "102", "49.99999")
        self.assertEqual(evaluate_test(a,b), ())

    def test_three_closes_require_exact_minimum_volume(self):
        a, b = fixture()
        a[22:] = [bar(22, "102"),bar(23, "103"),bar(24, "104","24.9999")]
        self.assertEqual(evaluate_test(a,b), ())
        a[24] = bar(24, "104","25")
        self.assertEqual(evaluate_test(a,b)[0].volume_multiple, Decimal("2.5"))

    def test_btc_adverse_limit_exact_decimal_both_directions(self):
        a, b = fixture(23)
        a[22] = bar(22, "102", "50")
        b[22] = bar(22, "99.7")
        self.assertEqual(len(evaluate_test(a,b)), 1)
        b[22] = bar(22, "99.699999")
        self.assertEqual(evaluate_test(a,b), ())
        a[22] = bar(22, "97", "50")
        b[22] = bar(22, "100.3")
        s, = evaluate_test(a,b)
        self.assertEqual(s.side, "short")
        self.assertEqual((s.stop,s.target), (Decimal(99),Decimal("90.045")))
        b[22] = bar(22, "100.300001")
        self.assertEqual(evaluate_test(a,b), ())

    def test_missing_or_too_close_opposition_cannot_invent_target(self):
        a,b = fixture(23)
        a[22] = bar(22, "102","50")
        a[4] = bar(4, high="102.01")
        self.assertEqual(evaluate_test(a,b), ())
        a[4] = bar(4)
        self.assertEqual(evaluate_test(a,b), ())

    def test_rejects_future_unaligned_duplicate_or_missing_candles(self):
        a,b = fixture()
        for asset, btc, at in (
            (a, b, T0+24*MINUTE),
            (a[:10]+a[11:], b, T0+25*MINUTE),
            (a[:10]+[a[9]]+a[10:], b, T0+25*MINUTE),
            (a, [replace(x,time=x.time+MINUTE) for x in b], T0+26*MINUTE),
            (a, [replace(x,time=x.time+timedelta(seconds=1)) for x in b], T0+26*MINUTE),
            (a, [replace(b[0],close=Decimal("NaN")), *b[1:]], T0+25*MINUTE)
        ):
            with self.subTest(asset=len(asset), btc=len(btc), at=at), self.assertRaises(ValueError):
                evaluate(asset, btc, as_of=at, config=CONFIG)

    def test_changing_future_cannot_move_signal_or_invent_prior_target(self):
        a,b = fixture(26)
        a[22] = bar(22,"102","50")
        a[23] = bar(23,"150","200",high="500")
        b[23] = bar(23,"110")
        self.assertEqual(evaluate_test(a[:23],b[:23]),tuple(
            s for s in evaluate_test(a,b) if s.decision_at<=T0+23*MINUTE))

    def test_ablation_is_deterministic_and_can_isolate_gates(self):
        a,b = fixture(23)
        a[22] = bar(22,"102","23")
        b[22] = bar(22,"99.6")
        report = ablate(a,b,as_of=T0+23*MINUTE,config=CONFIG)
        self.assertEqual(len(report), 8)
        self.assertEqual(report["confirmation+volume+btc"], ())
        self.assertEqual(report["volume"], ())
        self.assertEqual(report["btc"], ())
        self.assertEqual(report["confirmation"], ())
        self.assertEqual(len(report["none"]),1)
        self.assertEqual(report,ablate(a,b,as_of=T0+23*MINUTE,config=CONFIG))


if __name__ == "__main__":
    unittest.main()
