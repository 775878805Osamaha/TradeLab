import unittest

from pine_native_trade_list import read_trade_list


HEADER = b"Trade number,Type,Date and time,Signal,Price USD,Size (qty),Net PnL USD,Commission USD,Duration (bars)\n"
ENTRY = b"1,Entry short,2026-01-02 18:00,S,22.331,2.7,-0.22,0.11,2\n"
EXIT = b"1,Exit short,2026-01-02 21:00,S EXIT,22.441,2.7,-0.22,0.11,2\n"


class NativeTradeListTest(unittest.TestCase):
    def test_exit_first_file_has_one_trade_not_two(self):
        from decimal import Decimal
        result=read_trade_list(HEADER+EXIT+ENTRY,chart_timezone="UTC")
        self.assertEqual(1,len(result.trades))
        t=result.trades[0]
        self.assertEqual(("short","S EXIT",Decimal("2.7"),Decimal("22.441")),
                         (t.side,t.exit_id,t.size,t.exit_price))
        self.assertEqual(10800000,t.exit_ms-t.entry_ms)

    def test_missing_duplicate_and_inconsistent_legs(self):
        for content in (ENTRY,ENTRY+EXIT+EXIT,EXIT+ENTRY.replace(b"2.7",b"2.8")):
            with self.assertRaises(ValueError):
                read_trade_list(HEADER+content,chart_timezone="UTC")

    def test_dst_fold_requires_utc_and_pinned_bytes(self):
        a=ENTRY.replace(b"2026-01-02 18:00",b"2026-11-01 01:00")
        b=EXIT.replace(b"2026-01-02 21:00",b"2026-11-01 04:00")
        with self.assertRaisesRegex(ValueError,"ambiguous"):
            read_trade_list(HEADER+a+b,chart_timezone="America/New_York")
        with self.assertRaisesRegex(ValueError,"hash"):
            read_trade_list(HEADER+a+b,chart_timezone="UTC",expected_sha256="a"*64)
