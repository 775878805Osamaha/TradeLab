import unittest
from copy import deepcopy
from january_execution import first_difference, sample


class JanuaryTests(unittest.TestCase):
    def test_reject_unapproved_before_parsing(self):
        with self.assertRaisesRegex(ValueError, "unapproved"):
            sample(__file__)

    def test_control_and_first_difference(self):
        record = dict(start_ms=0, archive_sha256="a", bars_sha256="b", signals=[1,45],
                      fills=[[1,"buy","1","5","0.005"]],engine_equity=None,
                      reconstructed_equity=["10","9.995"])
        other = deepcopy(record)
        self.assertIsNone(first_difference(record,other))
        other["reconstructed_equity"][1]="10"
        self.assertEqual(first_difference(record,other)["bar"],1)
        other["fills"][0][4]="0.006"
        self.assertEqual(first_difference(record,other)["field"],"fee")
        other["signals"]=[2,45]
        with self.assertRaises(ValueError):
            first_difference(record,other)
