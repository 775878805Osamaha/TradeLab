import unittest
from datetime import datetime, timedelta, timezone

from binance_preview_deadline_diagnostics import HOST, SYMBOLS
from binance_preview_pair_receipt import compare


class PreviewPairReceiptTests(unittest.TestCase):
    stamp = datetime(2026, 12, 11, 22, 25, tzinfo=timezone.utc)

    def row(self, symbols, offset, outcome="verified_fresh"):
        start = self.stamp + timedelta(seconds=offset)
        verified = outcome == "verified_fresh"
        stop = outcome == "restriction_observed_stop"
        wire = {
            "curl_exit": 0 if verified or stop else 28,
            "http_status": 429 if stop else 200 if verified else 0,
            "connect_status": 200 if verified or stop else 0,
            "retry_after_observed": stop,
            "timing_ms": {"time_total": 4000 if verified else 8000},
            "phase_durations_ms": {},
            "phase_events": [] if verified or stop else [
                {"step": "proxy_connect_request", "offset_ms": 10},
                {"step": "curl_deadline_reported", "offset_ms": 8000},
            ],
        }
        return dict(symbols=list(symbols), started_utc=start.isoformat(),
                    finished_utc=(start + timedelta(seconds=8)).isoformat(), outcome=outcome,
                    snapshot_age_ms={s: 120 for s in symbols} if verified else {}, transport=wire)

    def arms(self, *, pair_offset=11, pair_outcome="verified_fresh"):
        common = dict(schema=1, scope="public_preview_24h_spot_only",
                      host=HOST, deadline_seconds=8)
        return (common | dict(mode="independent_preview_requests",
                              rows=[self.row((s,), 0) for s in SYMBOLS]),
                common | dict(mode="fixed_pair_control",
                              rows=[self.row(SYMBOLS, pair_offset, pair_outcome)]))

    def test_both_public_arms_are_not_app_recovery(self):
        got = compare(*self.arms())
        self.assertEqual(got["status"], "both_arms_observed_under_target")
        self.assertFalse(got["app_feed_recovery_proved"])
        self.assertFalse(got["same_network_route_proved"])

    def test_censored_connect_consumes_target_without_claiming_origin_fault(self):
        got = compare(*self.arms(pair_outcome="unverified_transport"))
        self.assertEqual(got["status"], "target_unproved")
        self.assertEqual(set(got["fixed_pair"].values()), {"connect_consumed_target"})

    def test_restrictions_always_stop_comparison(self):
        got = compare(*self.arms(pair_outcome="restriction_observed_stop"))
        self.assertEqual(got["status"], "restriction_observed_stop")
        a, b = self.arms(pair_outcome="restriction_observed_stop")
        b["rows"][0]["outcome"] = "unverified_transport"
        with self.assertRaisesRegex(ValueError, "restriction"):
            compare(a, b)

    def test_overlap_and_distant_arms_rejected(self):
        for seconds in (4, 181):
            with self.subTest(seconds=seconds), self.assertRaisesRegex(ValueError, "window"):
                compare(*self.arms(pair_offset=seconds))

    def test_partial_freshness_and_wrong_scope_are_not_comparable(self):
        a, b = self.arms()
        b["rows"][0]["snapshot_age_ms"] = {SYMBOLS[0]: 10}
        with self.assertRaisesRegex(ValueError, "freshness"):
            compare(a, b)
        a, b = self.arms()
        a["host"] = "elsewhere.example"
        with self.assertRaisesRegex(ValueError, "scope"):
            compare(a, b)

    def test_missing_transport_is_unverified_not_a_global_recovery(self):
        a, b = self.arms()
        b["rows"][0]["outcome"] = "curl_not_completed"
        b["rows"][0]["transport"] = None
        got = compare(a, b)
        self.assertEqual(got["status"], "target_unproved")
        self.assertEqual(set(got["fixed_pair"].values()), {"unverified"})


if __name__ == "__main__":
    unittest.main()
