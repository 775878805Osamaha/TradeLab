from copy import deepcopy
from decimal import Decimal
import unittest

from ict_replay_developing import PriceBar
from ict_replay_receipt_audit import audit


def bar(start, end, *ohlc):
    return PriceBar(start, end, tuple(map(Decimal, ohlc)))


class ReplayReceiptAuditTests(unittest.TestCase):
    def setUp(self):
        self.children = [bar(0, 5, 4, 5, 3, 4), bar(5, 10, 4, 7, 1, 2)]
        self.sealed = [bar(0, 10, 4, 7, 1, 2)]
        self.tape = []
        for time in [0, 5]:
            rows = [dict(requested_symbol="ETH", requested_timeframe="60", site=(1, 1),
                         offset=0, gaps="off", lookahead="on", chart_open_ms=time,
                         chart_close_ms=time+5, active_remote_window=(0, 10),
                         diagnostic_lookahead_enabled=True, component=k, returned=v)
                    for k, v in [("high", "7"), ("low", "1")]]
            self.tape.append(dict(bar_ms=time, requests=rows, truncated=False))

    def run_audit(self, tape):
        return audit(tape, self.children, self.sealed, symbol="ETH", frame="60",
                     site=(1, 1), child_ms=5, parent_ms=10)

    def test_discriminative_reads_and_first_close(self):
        report = self.run_audit(self.tape)
        self.assertEqual(report["counts"], {"both": 2, "sealed_only": 2})
        self.assertEqual(report["different_bars"], 1)
        self.assertEqual(report["first_difference"], (0, "high", "sealed_only"))
        self.tape[0]["requests"][0]["returned"] = "5"
        self.tape[0]["requests"][1]["returned"] = "42"
        self.assertEqual(self.run_audit(self.tape)["counts"],
                         {"both": 2, "prefix_only": 1, "neither": 1})

    def test_reject_partial_tape_and_duplicates(self):
        for tape in [self.tape[:1], self.tape[::-1], self.tape + self.tape]:
            with self.assertRaises(ValueError):
                self.run_audit(tape)
        altered = deepcopy(self.tape)
        altered[0]["requests"] += altered[0]["requests"][:1]
        with self.assertRaisesRegex(ValueError, "duplicate"):
            self.run_audit(altered)

    def test_fail_closed_on_wrong_provenance(self):
        for k, value in [("active_remote_window", (10, 20)),
                         ("chart_close_ms", 6), ("diagnostic_lookahead_enabled", False),
                         ("returned", "NaN")]:
            altered = deepcopy(self.tape)
            altered[0]["requests"][0][k] = value
            with self.assertRaises(ValueError):
                self.run_audit(altered)
        self.sealed = [bar(0, 10, 4, 8, 1, 2)]
        with self.assertRaisesRegex(ValueError, "differs"):
            self.run_audit(self.tape)
