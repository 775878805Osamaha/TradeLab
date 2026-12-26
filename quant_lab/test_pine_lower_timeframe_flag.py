"""Local fixed-feed checks for the documented lower_tf resolution flag."""
import unittest

from pine_frontend import PineError
from test_pine_dynamic_requests_stage19 import header
from test_pine_nested_requests_stage18 import B, bar, evaluate


class LowerTimeframeFlagTests(unittest.TestCase):
    def test_scalar_and_tuple_na_are_not_empty_arrays(self):
        source = '''
a=request.security_lower_tf("EX:SECOND","2",close,ignore_invalid_timeframe=true)
b=request.security_lower_tf(expression=time,ignore_invalid_timeframe=true,timeframe="2",symbol="EX:SECOND")
[c,d]=request.security_lower_tf("EX:SECOND","2",[close,time],ignore_invalid_timeframe=true)
plot(na(a) and na(b) and na(c) and na(d) ? 1 : 0)
'''
        for version in (5,6):
            for mode in ("historical","replay"):
                with self.subTest(version=version,mode=mode):
                    self.assertEqual(evaluate(header(version)+source,{},[bar(0,7)],mode=mode),
                                     [{"Plot":1}])

    def test_equal_and_unavailable_valid_intervals_keep_arrays(self):
        source = '''
a=request.security_lower_tf("EX:SECOND","1",time,ignore_invalid_timeframe=true)
b=request.security_lower_tf("EX:MISSING","1",close,ignore_invalid_symbol=true,ignore_invalid_timeframe=true)
plot(array.size(a),"same")
plot(array.size(b),"missing")
'''
        for version in (5,6):
            with self.subTest(version=version):
                self.assertEqual(evaluate(header(version)+source,{(B,"1"):[bar(0,33)]},[bar(0,7)]),
                                 [{"same":1,"missing":0}])

    def test_higher_interval_errors_before_feed_lookup_and_fifth_positional_not_rebound(self):
        for version in (5,6):
            for extra,expected in (("", "higher timeframe"),
                    (",ignore_invalid_timeframe=false", "higher timeframe"),
                    (",ignore_invalid_timeframe=1", "requires a boolean"),
                    (",false,true", "invalid request arguments")):
                with self.subTest(version=version,extra=extra), self.assertRaisesRegex(PineError,expected):
                    evaluate(header(version)+f'float[] a=request.security_lower_tf("EX:SECOND","2",close{extra})\n',
                             {},[bar(0,7)])
