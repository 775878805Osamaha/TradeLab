from io import BytesIO
import unittest

from .ep40_public_year import _minutes, START, _three
from .schema import Candle


class PublicYearTest(unittest.TestCase):
    def test_closed_aggregation_and_exact_base_volume(self):
        def make(i, op, hi, lo, cl, vol):
            return Candle(START+i*60000, START+(i+1)*60000, op,hi,lo,cl,vol)
        a = make(0,"9","10","9","10","0.1")
        b = make(1,"10","11","7","8","0.2")
        c = make(2,"8","9","8","9","0.00000001")
        self.assertEqual(_three(a,b,c), (START, START+180000,"9","11","7","9","0.30000001"))
        for bad in [(b,a,c), (a,a,c), (a,b,b), (a,c,b)]:
            with self.assertRaises(ValueError):
                _three(*bad)

    def test_gap_duplicate_partial_and_wrong_precision_fail(self):
        line = b'1735689600000,9,10,8,9,0,1735689659999,0,0,0,0,0\n'
        for data in [line, line+line, line.replace(b'9999', b'9998'),
                     line.replace(b'600000,', b'600000000,')]:
            with self.assertRaises(ValueError):
                list(_minutes(BytesIO(data)))
