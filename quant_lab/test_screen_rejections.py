"""Named reasons remain equivalent to the established deterministic policy."""
from itertools import product
import math
import unittest

from lab import POLICY, acceptable, screen_rejections


class ScreenRejectionTest(unittest.TestCase):
    def test_all_boundary_combinations_match_original_policy(self):
        for t,r,d,p,n in product(
            (POLICY.min_trades-1, POLICY.min_trades), (-1,0,.01,math.nan),
            (.09,.10,.11,math.nan), (None,1.19,1.2,math.nan),
            (POLICY.max_monthly_trades,POLICY.max_monthly_trades+1),
        ):
            metric = dict(trades=t,return_=r,max_drawdown=d,profit_factor=p,max_monthly_trades=n)
            metric["return"] = metric.pop("return_")
            expected = t>=POLICY.min_trades and r>0 and d<=.10 and p is not None and p>=1.2 and n<=POLICY.max_monthly_trades
            self.assertEqual(acceptable(metric),expected)
            self.assertEqual(not screen_rejections(metric),expected)

    def test_unknown_profit_factor_is_not_zero(self):
        metric = {"trades":0,"return":0.,"max_drawdown":.11,"profit_factor":None,
                  "max_monthly_trades":POLICY.max_monthly_trades+1}
        self.assertEqual(screen_rejections(metric),("insufficient_trades","nonpositive_return",
                        "drawdown_limit","profit_factor_unavailable","monthly_trade_limit"))
