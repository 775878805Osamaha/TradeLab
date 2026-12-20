import unittest

import test_paper
from paper_reconcile import reconcile


class PaperReviewTests(unittest.TestCase):
    setUp = test_paper.PaperBrokerTest.setUp
    quote = test_paper.PaperBrokerTest.quote
    reopen = test_paper.PaperBrokerTest.reopen

    def test_roundtrip_and_first_difference(self):
        from datetime import timedelta
        self.broker.submit(self.order, self.quote())
        self.now += timedelta(seconds=1)
        self.broker.manage("cut", "intent-1", 0, self.quote("110", "111"), reduce_by="1")
        self.now += timedelta(seconds=1)
        self.broker.mark(self.quote("121", "122"))
        snap = self.broker.reconciliation_snapshot()
        path = self.db.with_suffix(".parquet")
        report = reconcile(snap, path)
        self.assertEqual(3, report["fills"])
        self.assertIsNone(report["first_difference"])
        with self.assertRaises(FileExistsError):
            reconcile(snap, path)
        snap["events"][1][2]["fee"] = "99"
        self.assertEqual("fee", reconcile(snap)["first_difference"]["field"])

    def test_rejects_reordered_or_cross_position_events(self):
        self.broker.submit(self.order, self.quote())
        from datetime import timedelta
        self.now += timedelta(seconds=1)
        self.broker.mark(self.quote("121", "122"))
        snap = self.broker.reconciliation_snapshot()
        with self.assertRaisesRegex(ValueError, "gap"):
            reconcile(dict(snap, events=snap["events"][::-1]))
        close = snap["events"][-1][2]
        close["symbol"] = "BTCUSDT"
        with self.assertRaisesRegex(ValueError, "unmatched"):
            reconcile(snap)
        close["symbol"] = "ETHUSDT"
        close["remaining"] = "0.01"
        with self.assertRaisesRegex(ValueError, "remainder"):
            reconcile(snap)
        del close["remaining"], close["qty"]
        self.assertIsNone(reconcile(snap)["first_difference"])
        close["pnl"] = "0.00000000000000000001"
        self.assertEqual("pnl", reconcile(snap)["first_difference"]["field"])
