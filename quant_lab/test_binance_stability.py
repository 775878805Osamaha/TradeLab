import unittest

from binance_stability import summarize


def hold(generation=1, first=80, last=100, **overrides):
    return dict(generation=generation, first_valid_sequence=first,
                last_valid_sequence=last, status="verified_hold", accepted_diffs=4,
                forced_close_started=True, no_quote_after_disconnect=True,
                quote_safety_violations=0, nonmonotonic_accepted_sequence=0) | overrides


class StabilityReceiptTest(unittest.TestCase):
    def test_two_healthy_holds_on_new_generation_and_nonregressing_sequence(self):
        self.assertEqual(summarize([hold(), hold(2, 101, 130)], blackout_quote_blocked=True),
                         {"all_sessions_passed": True, "reconnect_verified": True})

    def test_stale_restart_fails_even_when_each_individual_hold_looks_healthy(self):
        for second in (hold(2, 99, 110), hold(1, 101, 130), hold(2, None, 110),
                       hold(2, 101, 130, accepted_diffs=0),
                       hold(2, 101, 130, forced_close_started=False),
                       hold(2, 101, 130, no_quote_after_disconnect=False)):
            with self.subTest(second=second):
                self.assertEqual(summarize([hold(), second], blackout_quote_blocked=True),
                                 {"all_sessions_passed": False, "reconnect_verified": False})

    def test_one_hold_cannot_establish_reconnect(self):
        self.assertEqual(summarize([hold()]),
                         {"all_sessions_passed": True, "reconnect_verified": None})

    def test_missing_or_unsafe_blackout_evidence_cannot_verify_reconnect(self):
        sessions = [hold(), hold(2, 101, 130)]
        for blocked in (None, False):
            self.assertEqual(summarize(sessions, blackout_quote_blocked=blocked),
                             {"all_sessions_passed": False, "reconnect_verified": False})


class OfflineIntervalTest(unittest.IsolatedAsyncioTestCase):
    async def test_wait_is_between_sessions_and_recorded(self):
        from contextlib import redirect_stdout
        from io import StringIO
        import json
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import patch

        from binance_stability import main

        order = []
        async def fake_session(gate, duration):
            order.append(("hold", duration))
            return hold() if len(order) == 1 else hold(2, 101, 130)

        async def fake_wait(duration):
            order.append(("offline", duration))

        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()), \
                patch("binance_stability.session", fake_session), \
                patch("binance_stability.asyncio.sleep", fake_wait):
            report = Path(tmp) / "receipt.json"
            self.assertFalse(await main(report, [35, 35], 18))
            result = json.loads(report.read_text())
        self.assertEqual(order, [("hold", 35), ("offline", 18), ("hold", 35)])
        self.assertEqual(result["disconnect_interval"]["requested_seconds"], 18)
        self.assertTrue(result["disconnect_interval"]["no_quote_before_reconnect"])
        self.assertTrue(result["reconnect_verified"])
