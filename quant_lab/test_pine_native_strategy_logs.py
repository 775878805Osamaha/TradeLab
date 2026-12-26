import unittest

from pine_native_strategy_logs import read_native_strategy_logs


META="TV7|META|1000|6|X:Y|60|0.01|1|regular|UTC|120|14|0.1"
B1="TV7|BAR|1000|6|7000|7500|0|100|0|14|0|1|0|14|20|na|0|16|8"
B2="TV7|BAR|1000|7|8000|8500|2.5|105|4|16|1|0|0|14|20|17|1|18|8"
T1="TV7|TRADE|14|E|X|2|7000|8000|16|18|0|4|8000"
T2="TV7|TRADE|15|F|Z|-1|7000|8000|16|18|0|-2|8000"
OP="TV7|OPEN|8000|0|G|2.5|8000|17|0|1"
END="TV7|END|2|9000|16|1"


def decode(lines):
    raw="Date,Message\n"+"".join(f"t,{line}\n" for line in lines)
    return read_native_strategy_logs(raw.encode(),expected_edges=((7000,7500),(8000,8500)))


class PineNativeStrategyLogsTest(unittest.TestCase):
    def test_multiple_trades_and_partial_session_preserved(self):
        x=decode([META,B1,B2,T1,T2,OP,END])
        self.assertEqual(14,x.prior_closed_count)
        self.assertEqual(["bar","bar","closed","closed","open"],[o.kind for o in x.observations])
        self.assertEqual(7500,x.observations[0].fields["time_close"])

    def test_missing_row_terminal_and_counter_fail_closed(self):
        for v in ([META,B2,T1,T2,OP,END], [META,B1,B2,T1,T2,END],
                  [META,B1,B2,T1,OP,END], [META,B1,B2,T1,T2,OP]):
            with self.subTest(v=v), self.assertRaises(ValueError):
                decode(v)

    def test_same_time_is_not_same_phase_and_index_is_verified(self):
        for replace in (T2.replace("|15|","|14|",1), T2[:-4]+"7000"):
            with self.assertRaises(ValueError):
                decode([META,B1,B2,T1,replace,OP,END])
