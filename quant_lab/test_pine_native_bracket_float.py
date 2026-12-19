from decimal import Decimal
import unittest

from pine_strategy import PineBroker, PineBrokerError, StrategyConfig


class NativeBracketFloatTest(unittest.TestCase):
    def broker(self, *, fix=False, side="long", **options):
        b=PineBroker(StrategyConfig(tick_size=".001",process_orders_on_close=True,
                                     verified_bracket_limit_float_noise=fix,**options))
        b.on_bar_open(0,4080.88)
        b.mark_close(0,4085.22)
        b.entry("E",side)
        return b

    def test_keep_raw_price_and_normalize_binary_noise_only(self):
        price=4085.22+50
        self.assertEqual("4135.219999999999",str(price))
        with self.assertRaisesRegex(PineBrokerError,"outside instrument ticks"):
            self.broker().exit("X","E",limit=price)
        b=self.broker(fix=True)
        b.exit("X","E",limit=price)
        bracket=b.pending_orders[-1]
        self.assertEqual(Decimal(str(price)),bracket.requested_limit)
        self.assertEqual(Decimal("4135.220"),bracket.limit)
        b.on_bar_close(0,4085.22)
        b.on_bar_open(1,4130,high=4135.22,low=4120,close=4134)
        self.assertEqual(Decimal("4135.22"),b.closed_trades[0].exit_price)

    def test_fractional_target_and_precise_decimal_still_rejected(self):
        for v in (4135.2198,Decimal("4135.219999999999")):
            with self.assertRaisesRegex(PineBrokerError,"outside instrument ticks"):
                self.broker(fix=True).exit("X","E",limit=v)
        with self.assertRaises(PineBrokerError):
            self.broker(fix=True,slippage_ticks=1)
