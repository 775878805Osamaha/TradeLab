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

    def test_timeline_and_settlement(self):
        base = dict(start_ms=0, archive_sha256="a", bars_sha256="b", signals=[1,3],
                    fills=[[1,"buy","1","5","0.005"],[3,"sell","1","6","0.006"]],
                    engine_equity=None, reconstructed_equity=["10","9.995","10","10.989"],
                    cash="10.989",position="0",reconstructed_drawdown=".0005")
        other = deepcopy(base)
        other["fills"][1][4] = "0.1"
        other["reconstructed_equity"][2] = "10.1"
        self.assertEqual(first_difference(base,other)["bar"],2)
        for field in ("cash","position","reconstructed_drawdown"):
            self.assertEqual(first_difference(base,dict(base,**{field:"2"}))["field"],field)
        self.assertEqual(first_difference(base,dict(base,fills=base["fills"][:1]))["bar"],3)
        for change in (dict(fills=base["fills"][::-1]),dict(cash="Infinity"),
                       dict(engine_equity=[1]),dict(reconstructed_equity=["NaN"]*4)):
            with self.assertRaises(ValueError):
                first_difference(base,dict(base,**change))
