import unittest
from pine_model_audit import log_rows, compare


A="LIQUIDITY_SWEEP,bearish,1764546900000,101.50,101.50"
B="FVG,bullish,1764546900000,100,101"
PREFIX="OMXICT1|forever|BINANCE:BTCUSDT|5m|1764547200000|1764547500000|"


class AuditTests(unittest.TestCase):
    def test_order_is_not_price_or_event_difference(self):
        a=log_rows([PREFIX+A+";"+B])
        b=log_rows([PREFIX+B+";"+A.replace("101.50","101.500")])
        result=compare(a,b)
        self.assertEqual((result["different_rows"],result["order_only_rows"],result["exact_matching_events"]),(0,1,2))

    def test_missing_and_first_event(self):
        a=log_rows([PREFIX+A+";"+B])
        b=log_rows([PREFIX+B])
        result=compare(a,b)
        self.assertEqual(result["different_candles"],1)
        self.assertEqual(result["first_difference"]["reference_only_types"],["LIQUIDITY_SWEEP"])
        self.assertEqual(result["first_difference"]["bar_open_utc"],"2025-12-01T00:00:00+00:00")
        self.assertEqual(compare(a,{})["shared_rows"],0)

    def test_duplicate_or_nonzero_observer_errors(self):
        with self.assertRaises(ValueError):
            log_rows([PREFIX+A,PREFIX+A])
        with self.assertRaisesRegex(ValueError,"incomplete"):
            log_rows(["OMXICTX1|fractal|BINANCE:BTCUSDT|5m|1764547200000|1764547500000|1763337600000|1|"])

if __name__=="__main__":
    unittest.main()
