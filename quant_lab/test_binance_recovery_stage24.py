import asyncio
from contextlib import asynccontextmanager
from unittest import IsolatedAsyncioTestCase
from unittest.mock import patch

from binance_attributed_research import attributed_run
from binance_stability import WireDepth, session
from spot_feed import SpotDepthGate


def diff(sequence, received):
    return WireDepth({"e": "depthUpdate", "s": "BTCUSDT", "E": received,
                      "U": sequence, "u": sequence,
                      "b": [["50", "1"]], "a": [["51", "2"]]}, 130), received


SNAPSHOT = {"lastUpdateId": 100, "bids": [["50", "1"]], "asks": [["51", "2"]]}


class PrivateCatchupTests(IsolatedAsyncioTestCase):
    async def run_deck(self, numbers, *, catch_up):
        gate = SpotDepthGate("BTCUSDT")
        receipts = [diff(i, ms) for i, ms in zip(numbers, [1000, 4000, 7000, 9500])]

        tail = iter(receipts)
        final_received = asyncio.Event()

        class Stream:
            async def recv_timestamped(self):
                value = next(tail, None)
                if value is None:
                    await asyncio.Future()
                if value is receipts[-1]:
                    final_received.set()
                return value

        @asynccontextmanager
        async def wire():
            yield Stream()

        async def snapshot():
            # Exercise the real concurrent FIFO while the REST transport is
            # withheld. Race completion of the final read and the response.
            await final_received.wait()
            self.assertIsNone(gate.quote(now_ms=10_000))
            return SNAPSHOT

        with patch("binance_stability.ms_now", return_value=10_000):
            outcome = await session(gate, 0, connect=wire, snapshot=snapshot, catch_up=catch_up)
        self.assertEqual(outcome["snapshot_sequence_floor"], 100)
        self.assertEqual(outcome["buffered_diffs"], 4)
        self.assertIsNone(gate.quote(now_ms=10_000))
        return gate, outcome

    async def test_identical_slow_snapshot_baseline_and_opt_in(self):
        base_gate, base = await self.run_deck((101, 102, 103, 104), catch_up=False)
        trial_gate, trial = await self.run_deck((101, 102, 103, 104), catch_up=True)
        self.assertEqual(base["status"], "stale_or_inconsistent_clock")
        self.assertIsNone(base_gate.last_published_sequence)
        self.assertEqual(trial["status"], "verified_hold")
        self.assertEqual(trial["first_valid_sequence"], 104)
        self.assertEqual(trial_gate.last_published_sequence, 104)
        self.assertEqual(trial["private_bootstrap_diffs"], 3)
        self.assertEqual(trial["accepted_diffs"], 1)
        self.assertEqual(trial["quote_safety_violations"], 0)

    async def test_recovery_neither_skips_a_gap_nor_leaks_partially_applied_book(self):
        gate, receipt = await self.run_deck((101, 102, 104, 105), catch_up=True)
        self.assertEqual(receipt["status"], "sequence_gap")
        self.assertEqual(receipt["private_bootstrap_diffs"], 2)
        self.assertEqual(receipt["accepted_diffs"], 0)
        self.assertIsNone(gate.last_published_sequence)

    async def test_publication_barrier_cannot_refresh_or_publish_an_old_diff(self):
        gate = SpotDepthGate("BTCUSDT")
        generation = gate.begin(hold_publication=True)
        self.assertTrue(gate.snapshot(generation, SNAPSHOT, received_at_ms=10_000))
        wire, source = diff(101, 1000)
        self.assertEqual(gate.update(generation, wire.data, received_at_ms=source,
                                     bootstrap_replay_age_ms=25_000), "applied")
        self.assertFalse(gate.release_bootstrap(generation, now_ms=10_000))
        self.assertIsNone(gate.quote(now_ms=4000))  # fresh for that instant, still withheld
        self.assertIsNone(gate.last_published_sequence)
        gate.disconnect()
        self.assertFalse(gate.release_bootstrap(generation, now_ms=4000))
        gen = gate.begin()
        self.assertTrue(gate.snapshot(gen, SNAPSHOT, received_at_ms=10_000))
        self.assertEqual(gate.update(gen, wire.data, received_at_ms=source,
                                     bootstrap_replay_age_ms=25_000), "invalid_diff")
        self.assertIsNone(gate.quote(now_ms=10_000))


class ReacquisitionTests(IsolatedAsyncioTestCase):
    async def exercise(self, failures, *, opt):
        calls = []
        pauses = []
        async def pause(seconds):
            pauses.append(seconds)

        async def hold(gates, seconds, **kwargs):
            failure = failures[len(calls)]
            gate = gates["BTCUSDT"]
            generation = gate.begin()
            calls.append({"generation": generation, "watermark": gate.last_published_sequence,
                          "catch_up": kwargs.get("catch_up", False)})
            if failure:
                gate.disconnect()
                return {"status": "blocked", "error": failure, "symbols": {},
                        "no_quotes_after_disconnect": {"BTCUSDT": True}}
            seq = 100+len(calls)
            self.assertTrue(gate.snapshot(generation, dict(SNAPSHOT, lastUpdateId=seq-1), received_at_ms=1000))
            d, ms = diff(seq, 1000)
            self.assertEqual(gate.update(generation, d.data, received_at_ms=ms), "applied")
            self.assertEqual(gate.quote(now_ms=1000).sequence, seq)
            gate.disconnect()
            return {"status": "finished", "symbols": {"BTCUSDT": {
                "status": "verified_hold", "forced_close_started": True,
                "no_quote_after_disconnect": True, "accepted_diffs": 1, "generation": generation,
                "first_valid_sequence": seq, "last_valid_sequence": seq,
                "quote_safety_violations": 0, "nonmonotonic_accepted_sequence": 0}},
                "no_quotes_after_disconnect": {"BTCUSDT": True}}

        with patch("binance_attributed_research.combined_hold", new=hold):
            out = await attributed_run(("BTCUSDT",), (10, 10), 3, connect=lambda: None,
                                       pause=pause, recover_once=opt)
        return out, calls, pauses

    async def test_reconnect_with_previously_published_watermark_and_single_retry(self):
        failed = {"error": "timeout"}
        old, plain, plain_delays = await self.exercise((None, failed), opt=False)
        new, used, delays = await self.exercise((None, failed, None), opt=True)
        self.assertFalse(old["all_sessions_passed"])
        self.assertTrue(new["all_sessions_passed"])
        self.assertFalse(new["all_wire_attempts_passed"])
        self.assertEqual(new["symbols"]["BTCUSDT"]["adjacent_reconnects_verified"], 1)
        self.assertEqual(new["reacquisitions_attempted"], 1)
        self.assertEqual(plain_delays, [3])
        self.assertEqual(delays, [3, 1])
        self.assertEqual([x["watermark"] for x in used], [None, 101, 101])
        self.assertTrue(all(x["catch_up"] for x in used))
        self.assertEqual(len({x["generation"] for x in used}), 3)
        self.assertEqual(new["ordered_holds"][1]["recovery_attempt"]["first"]["error"], failed)

    async def test_no_retry_for_access_limit_or_malformed_envelope(self):
        for error in ("ws_proxy_http_error", "CombinedProtocolError", "http_error"):
            report, calls, _ = await self.exercise((None, {"error": error, "status": 429}), opt=True)
            self.assertEqual(len(calls), 2)
            self.assertFalse(report["all_sessions_passed"])
            self.assertEqual(report["reacquisitions_attempted"], 0)

    async def test_budget_is_global_including_an_unsuccessful_retry(self):
        t = {"error": "timeout"}
        report, calls, delays = await self.exercise((t, t, t), opt=True)
        self.assertEqual(len(calls), 3)
        self.assertEqual(delays, [1, 3])
        self.assertFalse(report["all_sessions_passed"])
        self.assertEqual(report["reacquisitions_attempted"], 1)
