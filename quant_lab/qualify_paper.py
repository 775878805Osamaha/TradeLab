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
