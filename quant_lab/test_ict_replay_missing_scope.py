import csv
import json
from pathlib import Path
import tempfile
import unittest

from ict_replay_missing_scope import audit

BASE=1764165600000


class ReplayScopeTests(unittest.TestCase):
    def result(self,replay_ids=("X","X"),confirmed=True,mode="native-replay"):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d)/"capture.csv"
            with p.open("w",newline="") as f:
                w=csv.writer(f)
                w.writerow(("Date","Message"))
                for i,s in enumerate(replay_ids):
                    a=BASE+i*300000
                    w.writerow(("fixture", "|".join([
                        "OMXHTF1",mode,"="+json.dumps({"symbol":"BTC","replay":"replay-feed."+s}),
                        "ETH","5",str(BASE),str(a),str(a+300000),"1",
                        "false,true,"+str(confirmed).lower(),*(["NaN,NaN,NaN"]*6)
                    ])))
            return audit(p,chart="BTC",pair="ETH",start=BASE,end=BASE+600000)

    def test_missing_counts_and_session_redaction(self):
        r=self.result(("PRIVATE","PRIVATE"))
        self.assertEqual((r["bars"],r["read_tuples"]),(2,12))
        self.assertEqual(set(r["missing_by_query"].values()),{2})
        self.assertNotIn("PRIVATE",json.dumps(r))
        self.assertFalse(r["forever_causality_established"])

    def test_mixed_identity_and_incomplete_capture_rejected(self):
        with self.assertRaisesRegex(ValueError,"changed replay feed"):
            self.result(("A","B"))
        with self.assertRaisesRegex(ValueError,"incomplete confirmed"):
            self.result(confirmed=False)
        with self.assertRaisesRegex(ValueError,"wrapped replay"):
            self.result(mode="reload")
