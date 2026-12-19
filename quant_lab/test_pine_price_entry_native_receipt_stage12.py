from dataclasses import replace
from decimal import Decimal as D
import unittest

from pine_price_entry_native_receipt_stage12 import ChartBar, ProbeInputs, compare_native
from pine_price_orders import HistoricalBar


class PriceEntryReceiptTests(unittest.TestCase):
    scope = (ChartBar(1_000, 2_000, HistoricalBar(0, 100, 101, 99, 100)),
             ChartBar(2_000, 3_000, HistoricalBar(1, 99, 100, 98, 99)))
    expected = ProbeInputs("BINANCE:TEST", "1", D(".01"), D(1), "limit", "long", D("1.25"), limit=D("99.90"))
    raw = b'''Date,Message
a,P12ORDER|SUB|500|35|1000|BINANCE:TEST|1|0.01|1|limit|long|1.25|99.90|NaN|1
a,P12ORDER|BAR|0|1000|2000|100|101|99|100|NaN|NaN|NaN|NaN
b,P12ORDER|BAR|1|2000|3000|99|100|98|99|2000|99|1.25|0.309375
b,P12ORDER|END|2
'''

    def test_accepts_coherent_synthetic_round_trip_not_native_evidence(self):
        r = compare_native(self.raw, expected=self.expected, bars=self.scope)
        self.assertEqual((r["compared_bars"], r["native_first_bar_index"]), (2, 35))
        self.assertEqual(r["differences"], ())
        self.assertEqual(r["local_fills"][0].quantity, D("1.25"))

    def test_fails_missing_marker_or_wrong_independent_ohlc(self):
        for altered in (self.raw.replace(b"b,P12ORDER|END|2\n", b""),
                        self.raw.replace(b"99|100|98|99", b"99|100|97|99"),
                        self.raw.replace(b"BINANCE:TEST", b"BINANCE:WRONG")):
            with self.assertRaises(ValueError):
                compare_native(altered, expected=self.expected, bars=self.scope)
        with self.assertRaisesRegex(ValueError, "hash"):
            compare_native(self.raw, expected=self.expected, bars=self.scope, expected_sha256="0"*64)

    def test_keeps_disagreement_and_fails_unexpected_missing_fields(self):
        r = compare_native(self.raw.replace(b"0.309375", b"0.31"),
                           expected=self.expected, bars=self.scope)
        self.assertEqual(r["differences"], ((1, "native_entry_state"),))
        with self.assertRaisesRegex(ValueError, "partially absent"):
            compare_native(self.raw.replace(b"0.309375", b"NaN"),
                           expected=self.expected, bars=self.scope)

    def test_cancellation_requires_matching_receipt(self):
        with self.assertRaisesRegex(ValueError, "unexpected cancellation"):
            compare_native(self.raw, expected=replace(self.expected, cancel_after=1), bars=self.scope)
        r = compare_native(self.raw.replace(b"b,P12ORDER|BAR", b"b,P12ORDER|CANCEL|1\nb,P12ORDER|BAR"),
                           expected=replace(self.expected, cancel_after=1), bars=self.scope)
        self.assertEqual(r["differences"], ())  # Cancellation occurs after this bar's open fill.


if __name__ == "__main__":
    unittest.main()
