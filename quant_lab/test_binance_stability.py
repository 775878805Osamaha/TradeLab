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

    async def test_single_default_probe_honors_restrictions_without_second_connection(self):
        from contextlib import redirect_stdout
        from io import StringIO
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import AsyncMock, patch
        from binance_stability import main
        blocked = hold(status="transport_or_gate_blocked",provider_restriction_observed=True)
        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()), \
                patch("binance_stability.session",new=AsyncMock(return_value=blocked)) as check:
            self.assertTrue(await main(Path(tmp)/"blocked.json",[30,30],10))
        check.assert_awaited_once()



class SnapshotRecoveryTest(unittest.IsolatedAsyncioTestCase):
    async def test_timeout_retries_same_route_and_retains_diff_receive_times(self):
        import asyncio
        import json
        from binance_stability import fetch_snapshot_buffered
        from spot_feed import SpotDepthGate

        gate = SpotDepthGate("BTCUSDT")
        generation = gate.begin()
        snapshot = {"lastUpdateId": 103, "bids": [["100","1"]], "asks": [["101","1"]]}

        def diff(seq):
            return {"e": "depthUpdate", "s": "BTCUSDT", "U": seq, "u": seq,
                    "E": 900 + seq, "b": [], "a": []}

        stream = asyncio.Queue()
        for seq in (102, 103, 104, 105):
            stream.put_nowait(json.dumps(diff(seq)))
        stream.recv = stream.get
        attempts, calls, sleeps = [], [], []

        async def request():
            self.assertIsNone(gate.quote(now_ms=1001))
            calls.append(None)
            if len(calls) == 1:
                raise TimeoutError()
            await asyncio.sleep(0)
            return snapshot

        async def pause(seconds):
            sleeps.append(seconds)
            await asyncio.sleep(0)

        times = iter((1002, 1003, 1004, 1005))
        data, wire = await fetch_snapshot_buffered(
            stream, (json.dumps(diff(101)), 1001), attempts, snapshot=request,
            pause=pause, clock=lambda: next(times))
        self.assertEqual(data, snapshot)
        self.assertEqual(sleeps, [.25])
        self.assertEqual([x["status"] for x in attempts], ["failed", "received"])
        self.assertTrue(gate.snapshot(generation, data, received_at_ms=1005))
        self.assertIsNone(gate.quote(now_ms=1005))
        # Test the real gate in order across both buffered (if any) and the
        # still-live stream; no old quote before the bridging diff.
        while not stream.empty():
            wire.append((await stream.get(), next(times)))
        self.assertEqual([gate.update(generation, json.loads(raw), received_at_ms=receipt)
                          for raw, receipt in wire],
                         ["old_update", "old_update", "duplicate", "applied", "applied"])
        self.assertEqual(gate.quote(now_ms=1005).sequence, 105)

    async def test_snapshot_completion_cancels_idle_receive_and_keeps_concurrent_result(self):
        import asyncio
        from binance_stability import fetch_snapshot_buffered

        for complete_read in (False, True):
            reading = asyncio.Event()
            drained = asyncio.Event()
            release_read = asyncio.Event()
            async def receive():
                reading.set()
                try:
                    if not complete_read:
                        await release_read.wait()
                    return "second"
                finally:
                    drained.set()

            async def request():
                await reading.wait()
                return "snapshot"

            stream = type("Stream", (), {"recv": staticmethod(receive)})()
            data, buffered = await asyncio.wait_for(
                fetch_snapshot_buffered(stream, ("first",1), [], snapshot=request,
                                        clock=lambda: 2), timeout=2)
            self.assertEqual(data,"snapshot")
            self.assertEqual(buffered,[("first",1),("second",2)] if complete_read else [("first",1)])
            self.assertTrue(drained.is_set())

    async def test_policy_and_malformed_responses_are_not_retried(self):
        import asyncio
        from urllib.error import HTTPError
        from binance_stability import fetch_snapshot_buffered

        async def no_receive():
            await asyncio.Event().wait()

        for failure in (HTTPError("https://example.invalid", 429, "limit", None, None),
                        HTTPError("https://example.invalid", 451, "blocked", None, None),
                        HTTPError("https://example.invalid", 503, "busy", {"Retry-After": "10"}, None),
                        ValueError("malformed snapshot")):
            attempts = []
            async def request():
                raise failure
            stream = type("Stream", (), {"recv": staticmethod(no_receive)})()
            with self.assertRaises(type(failure)):
                await fetch_snapshot_buffered(stream, ("first", 1), attempts, snapshot=request)
            self.assertEqual(len(attempts), 1)

    async def test_buffer_pressure_never_publishes_snapshot(self):
        import asyncio
        from binance_stability import fetch_snapshot_buffered

        stopped = asyncio.Event()
        started = asyncio.Event()
        async def request():
            started.set()
            try:
                await asyncio.Event().wait()
            finally:
                stopped.set()

        async def receive():
            await started.wait()
            return "next"

        stream = type("Stream", (), {"recv": staticmethod(receive)})()
        with self.assertRaisesRegex(RuntimeError, "buffer limit"):
            await fetch_snapshot_buffered(stream, ("first", 1), [], snapshot=request, buffer_limit=2)
        self.assertTrue(stopped.is_set())

class MultiSymbolStabilityTest(unittest.IsolatedAsyncioTestCase):
    async def test_btc_and_eth_have_independent_gates_even_with_opposite_sequence_scales(self):
        from contextlib import redirect_stdout
        from io import StringIO
        import json
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import patch

        from binance_stability import multi_main

        by_symbol = {}
        async def fake_session(gate, duration, *, snapshot):
            history = by_symbol.setdefault(gate.symbol, [])
            history.append(gate)
            base = 5000 if gate.symbol == "BTCUSDT" else 2
            return hold(len(history), base+len(history)-1, base+len(history))

        async def fake_wait(seconds):
            self.assertEqual(seconds, 11)

        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()), \
                patch("binance_stability.asyncio.sleep", fake_wait):
            path = Path(tmp) / "valid.json"
            self.assertFalse(await multi_main(path, ["BTCUSDT","ETHUSDT"], [30,30], 11,
                                              depth_limit=100, run_session=fake_session))
            result = json.loads(path.read_text())
        self.assertIs(by_symbol["BTCUSDT"][0],by_symbol["BTCUSDT"][1])
        self.assertIs(by_symbol["ETHUSDT"][0],by_symbol["ETHUSDT"][1])
        self.assertIsNot(by_symbol["BTCUSDT"][0],by_symbol["ETHUSDT"][0])
        self.assertEqual(result["disconnect_interval"]["no_quotes_by_symbol"],
                         {"BTCUSDT":True, "ETHUSDT":True})
        self.assertTrue(all(item["reconnect_verified"] for item in result["symbols"].values()))

    async def test_limit_error_does_not_repeat_next_hold_and_keeps_failed_verdict(self):
        from contextlib import redirect_stdout
        from io import StringIO
        import json
        from pathlib import Path
        from tempfile import TemporaryDirectory
        from unittest.mock import patch
        from urllib.error import HTTPError

        from binance_stability import multi_main

        network_calls = []
        attempts = []
        async def fake_thread(function, *args, **kwargs):
            network_calls.append(kwargs["symbol"])
            raise HTTPError("https://data-api.binance.vision",429,"limited",None,None)
        async def run_session(gate, duration, *,snapshot):
            attempts.append(gate.symbol)
            with self.assertRaises((HTTPError, RuntimeError)):
                await snapshot()
            return hold(status="blocked",accepted_diffs=0)

        with TemporaryDirectory() as tmp, redirect_stdout(StringIO()), \
                patch("binance_stability.asyncio.to_thread", fake_thread), \
                patch("binance_stability.asyncio.sleep", return_value=None):
            path = Path(tmp) / "blocked.json"
            self.assertTrue(await multi_main(path, ["BTCUSDT","ETHUSDT"], [30,30], 11,
                                             run_session=run_session))
            receipt = json.loads(path.read_text())
        self.assertEqual(network_calls, ["BTCUSDT"])
        self.assertEqual(attempts, ["BTCUSDT","ETHUSDT"])
        self.assertTrue(receipt["provider_restriction_observed"])
        self.assertFalse(any(row["requested_holds_completed"] for row in receipt["symbols"].values()))

    def test_invalid_probe_cannot_create_unbounded_or_untrusted_endpoints(self):
        from binance_stability import probe_parameters
        for symbols, holds, between, depth in (
            (["BTCUSDT","BTCUSDT"],[30],0,100),
            (["BTCUSDT","ETHUSDT","SOLUSDT"],[30],0,100),
            (["BAD/SYMBOL"],[30],0,100),
            (["BTCUSDT"],[5000],0,100),
            (["BTCUSDT"],[30],1,100),
            (["BTCUSDT"],[30],0,5000),
        ):
            with self.subTest(symbols=symbols,holds=holds,between=between,depth=depth):
                with self.assertRaises(ValueError):
                    probe_parameters(symbols,holds,between,depth)

class BootstrapFloorSafetyTest(unittest.IsolatedAsyncioTestCase):
    async def test_behind_rest_returns_second_consistent_snapshot_without_publishing(self):
        import asyncio
        from binance_stability import fetch_snapshot_buffered
        calls = []
        report = []
        async def receive():
            await asyncio.Event().wait()
        async def snapshot():
            calls.append(None)
            return {"lastUpdateId": 700 if len(calls) == 1 else 800}
        async def pause(seconds):
            self.assertEqual(seconds,.25)
        stream = type("Stream", (), {"recv":staticmethod(receive)})()
        raw, frames = await fetch_snapshot_buffered(stream, ("first",1), report, snapshot=snapshot,
                                                   pause=pause, sequence_floor=750)
        self.assertEqual(raw["lastUpdateId"],800)
        self.assertEqual(frames,[("first",1)])
        self.assertEqual([r["attempt"] for r in report],[1,2])
        self.assertEqual(report[0]["failure"]["error"],"SnapshotBehindStream")

    async def test_no_additional_attempts_after_behind_retry_is_exhausted(self):
        import asyncio
        from binance_stability import fetch_snapshot_buffered, SnapshotBehindStream
        attempts=[]
        async def receive():
            await asyncio.Event().wait()
        async def snapshot():
            return {"lastUpdateId": 700}
        async def pause(seconds):
            pass
        stream=type("Stream", (), {"recv":staticmethod(receive)})()
        with self.assertRaises(SnapshotBehindStream):
            await fetch_snapshot_buffered(stream, ("first",1), attempts, snapshot=snapshot,
                                          pause=pause, sequence_floor=750)
        self.assertEqual(len(attempts),2)

    async def test_quote_revoked_before_websocket_close_awaits(self):
        from contextlib import asynccontextmanager
        from binance_stability import _close_quote_before_transport_exit
        from spot_feed import SpotDepthGate
        gate=SpotDepthGate("ETHUSDT")
        generation=gate.begin()
        self.assertTrue(gate.snapshot(generation, {"lastUpdateId":1,"bids":[["10","1"]],
                            "asks":[["11","1"]]}, received_at_ms=1000))
        self.assertEqual(gate.update(generation, {"e":"depthUpdate","s":"ETHUSDT","U":2,
            "u":2,"E":1001,"b":[],"a":[]},received_at_ms=1001),"applied")
        events=[]
        @asynccontextmanager
        async def transport():
            try:
                yield object()
            finally:
                self.assertIsNone(gate.quote(now_ms=1001))
                events.append("transport_close")
        async with _close_quote_before_transport_exit(transport,gate,events.append):
            self.assertIsNotNone(gate.quote(now_ms=1001))
        self.assertEqual(events,["quote_revoked_before_transport_exit","transport_close"])

    def test_replay_floor_preserves_bridge_and_previous_watermark(self):
        import json
        from binance_stability import _snapshot_sequence_floor
        from spot_feed import SpotDepthGate
        gate=SpotDepthGate("ETHUSDT")
        generation=gate.begin()
        delta={"e":"depthUpdate","s":"ETHUSDT","U":21,"u":24,"E":1000,"b":[],"a":[]}
        self.assertEqual(_snapshot_sequence_floor(json.dumps(delta),gate),20)
        self.assertTrue(gate.snapshot(generation,{"lastUpdateId":20,"bids":[["10","1"]],
                        "asks":[["11","1"]]},received_at_ms=1000))
        self.assertEqual(gate.update(generation,delta,received_at_ms=1000),"applied")
        self.assertEqual(gate.quote(now_ms=1000).sequence,24)
        gate.begin()
        self.assertEqual(_snapshot_sequence_floor(json.dumps(delta),gate),24)
        for invalid in (dict(delta,s="BTCUSDT"),dict(delta,U=25),dict(delta,U=True),
                        dict(delta,pu=19)):
            with self.assertRaises(ValueError):
                _snapshot_sequence_floor(json.dumps(invalid),gate)

    def test_websocket_proxy_rejection_is_policy_stop_and_safe_receipt(self):
        from types import SimpleNamespace
        from binance_stability import _provider_restriction
        from binance_live_smoke import issue
        error = type("InvalidProxyStatus", (Exception,), {})()
        error.response = SimpleNamespace(status_code=407, headers={"x-private": "secret"})
        self.assertTrue(_provider_restriction(error))
        self.assertEqual(issue(error), {"error":"ws_proxy_http_error","status":407})

class RecoveryBudgetTest(unittest.IsolatedAsyncioTestCase):
    async def test_real_sequence_gap_uses_new_generation_without_releasing_old_quote(self):
        from spot_feed import SpotDepthGate
        from binance_stability import ms_now, run_bounded_recovery
        gate=SpotDepthGate("BTCUSDT")
        generations=[]
        def snapshot(seq):
            return {"lastUpdateId":seq,"bids":[["99","1"]],"asks":[["101","1"]]}
        def event(seq, now):
            return {"e":"depthUpdate","s":"BTCUSDT","U":seq,"u":seq,"E":now,"b":[],"a":[]}
        async def run(active,duration,*,snapshot):
            self.assertIs(active,gate)
            now=ms_now()
            gen=gate.begin()
            generations.append(gen)
            if len(generations)==1:
                self.assertTrue(gate.snapshot(gen,await snapshot(10),received_at_ms=now))
                self.assertEqual(gate.update(gen,event(11,now),received_at_ms=now),"applied")
                self.assertEqual(gate.quote(now_ms=now).sequence,11)
                self.assertEqual(gate.update(gen,event(14,now),received_at_ms=now),"sequence_gap")
                return {"status":"sequence_gap","generation":gen,"last_valid_sequence":11}
            old=generations[0]
            self.assertIsNone(gate.quote(now_ms=now))
            self.assertEqual(gate.update(old,event(12,now),received_at_ms=now),"snapshot_required")
            self.assertTrue(gate.snapshot(gen,await snapshot(14),received_at_ms=now))
            self.assertIsNone(gate.quote(now_ms=now))
            self.assertEqual(gate.update(gen,event(15,now),received_at_ms=now),"applied")
            self.assertEqual(gate.quote(now_ms=now).sequence,15)
            gate.disconnect()
            return {"status":"verified_hold","generation":gen,"first_valid_sequence":15}
        async def get_snapshot(seq):
            return snapshot(seq)
        async def pause(seconds):
            self.assertEqual(seconds,1.0)
            self.assertIsNone(gate.quote(now_ms=ms_now()))
        report=await run_bounded_recovery(gate,30,snapshot=get_snapshot,run_session=run,pause=pause)
        self.assertFalse(generations[0]==generations[1])
        self.assertTrue(report["hold_was_not_continuous"])
        self.assertEqual(report["recovery_attempt"]["status"],"sequence_gap")
        self.assertEqual(report["status"],"verified_hold")

    async def test_no_retry_for_malformed_data_policy_or_non_transient_errors(self):
        from unittest.mock import AsyncMock
        from spot_feed import SpotDepthGate
        from binance_stability import run_bounded_recovery
        cases=(
            {"status":"sequence_gap","provider_restriction_observed":True},
            {"status":"invalid_diff"},
            {"status":"invalid_or_exhausted_book"},
            {"status":"transport_or_gate_blocked","phase":"rest_snapshot",
             "error":{"error":"http_error","status":429}},
            {"status":"transport_or_gate_blocked","phase":"rest_snapshot",
             "error":{"error":"RuntimeError"}},
        )
        for receipt in cases:
            with self.subTest(receipt=receipt):
                fn,pause=AsyncMock(return_value=receipt),AsyncMock()
                self.assertEqual(await run_bounded_recovery(
                    SpotDepthGate("ETHUSDT"),30,snapshot=None,run_session=fn,pause=pause),receipt)
                fn.assert_awaited_once()
                pause.assert_not_awaited()

    async def test_one_retry_cap_and_no_reconnect_when_peer_stops_during_wait(self):
        from unittest.mock import AsyncMock
        from spot_feed import SpotDepthGate
        from binance_stability import run_bounded_recovery
        timeout=lambda g: {"generation":g,"status":"transport_or_gate_blocked",
                           "phase":"ws_handshake","error":{"error":"timeout"}}
        gate=SpotDepthGate("ETHUSDT")
        fn,pause=AsyncMock(side_effect=[timeout(1),timeout(2)]),AsyncMock()
        result=await run_bounded_recovery(gate,30,snapshot=None,run_session=fn,pause=pause)
        self.assertEqual(fn.await_count,2)
        self.assertEqual(result["recovery_attempt"],timeout(1))
        pause.assert_awaited_once_with(1.0)
        blocked=False
        async def wait(_):
            nonlocal blocked
            blocked=True
        fn=AsyncMock(return_value=timeout(1))
        result=await run_bounded_recovery(gate,30,snapshot=None,run_session=fn,pause=wait,
                                          provider_blocked=lambda:blocked)
        fn.assert_awaited_once()
        self.assertEqual(result["recovery_denied"],"provider_restricted_during_backoff")

    async def test_reject_success_label_without_new_generation_or_monotonic_sequence(self):
        from unittest.mock import AsyncMock
        from spot_feed import SpotDepthGate
        from binance_stability import run_bounded_recovery
        bad={"status":"sequence_gap","generation":7,"last_valid_sequence":60}
        for report,reason in (
                ({"status":"verified_hold","generation":7,"first_valid_sequence":62},"generation_not_advanced"),
                ({"status":"verified_hold","generation":8,"first_valid_sequence":58},"sequence_regressed")):
            got=await run_bounded_recovery(SpotDepthGate("BTCUSDT"),30,snapshot=None,
                run_session=AsyncMock(side_effect=[bad,report]),pause=AsyncMock())
            self.assertEqual(got["status"],"sequence_gap")
            self.assertEqual(got["recovery_denied"],reason)

    async def test_cancellation_during_backoff_never_opens_new_transport(self):
        import asyncio
        from unittest.mock import AsyncMock
        from spot_feed import SpotDepthGate
        from binance_stability import ms_now,run_bounded_recovery
        gate=SpotDepthGate("BTCUSDT")
        entered=asyncio.Event()
        attempt=AsyncMock(return_value={"status":"unexpected_silence","generation":1})
        async def backoff(_):
            entered.set()
            await asyncio.Event().wait()
        task=asyncio.create_task(run_bounded_recovery(gate,30,snapshot=None,
                                           run_session=attempt,pause=backoff))
        await asyncio.wait_for(entered.wait(),1.0)
        task.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await task
        attempt.assert_awaited_once()
        self.assertIsNone(gate.quote(now_ms=ms_now()))
