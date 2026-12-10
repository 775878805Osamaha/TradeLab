import asyncio
import json
import os
from pathlib import Path
import sys
from types import ModuleType, SimpleNamespace
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from urllib.error import HTTPError

from binance_attributed_research import (
    SnapshotProxyRefusal, attributed_run, attributed_snapshot, project_curl, run_curl,
    witnessed_websocket, last_websocket_boundary, OfficialWebSocketRedirect,
)


TRACE = b"""12:00:00.000000 * Uses proxy env variable HTTPS_PROXY == 'http://token@private.example'
12:00:00.001000 > CONNECT data-api.binance.vision:443 HTTP/1.1
12:00:00.001001 > Proxy-Authorization: Basic private-token
12:00:03.000000 < HTTP/1.1 200 Connection established
12:00:03.001000 * SSL connection using TLSv1.3
12:00:03.002000 > GET /api/v3/depth HTTP/1.1
12:00:03.003000 < HTTP/1.1 200 okay
"""


def response_args(args):
    return Path(args[args.index("--output")+1]), args[-1]


class PhaseReceiptTests(unittest.TestCase):
    def test_only_safe_fields_leave_curl(self):
        out = b'{"response_code":200,"http_connect":200,"time_connect":0.002,"url":"token@private.example","remote_ip":"203.0.113.1"}\n'
        r = project_curl(0,out,TRACE)
        self.assertEqual(r["phase"],"https_response_ok")
        self.assertEqual(r["timing_ms"]["time_connect"],2.0)
        self.assertEqual([a["step"] for a in r["phase_events"]],
                         ["proxy_connect_request","proxy_connect_response","tls_negotiated_reported",
                          "target_get_request","target_http_headers"])
        self.assertNotRegex(str(r), "private|token|203.0.113")
        self.assertEqual(project_curl(28,b'{"proxy_used":1}\n',TRACE.splitlines()[0]+b"\n")["phase"],
                         "proxy_route_before_connect_response_unlocalized")

    def test_absent_timers_do_not_prove_failure_at_dns_or_tcp(self):
        for code,reason in ((5,"proxy_name_resolution_failure"),(6,"target_name_resolution_failure"),
                            (28,"proxy_route_before_connect_response_unlocalized")):
            r = project_curl(code,b'{"proxy_used":1}\n',b"")
            self.assertEqual(r["phase"],reason)


class WebSocketWitnessTests(unittest.IsolatedAsyncioTestCase):
    async def test_distinguishes_before_origin_and_upgrade_failure(self):
        class InvalidStatus(Exception):
            def __init__(self, code):
                self.response = SimpleNamespace(status_code=code, headers={"Location":"wss://example.invalid"})
        class ClientConnection:
            def connection_made(self, _): return "transport"
            async def handshake(self, fail):
                if fail == "redirect":
                    raise InvalidStatus(302)
                if fail:
                    raise ValueError("invalid handshake")
        fake_module = ModuleType("websockets.asyncio.client")
        fake_module.ClientConnection = ClientConnection
        exceptions = ModuleType("websockets.exceptions")
        exceptions.InvalidStatus = InvalidStatus
        with patch.dict(sys.modules, {"websockets.asyncio.client":fake_module,
                                      "websockets.exceptions":exceptions}), \
                patch("binance_attributed_research.websocket_combined",
                      side_effect=lambda symbols, connection_factory: connection_factory):
            phases=[]
            cls=witnessed_websocket(("BTCUSDT","ETHUSDT"), phases)
            self.assertEqual(last_websocket_boundary(phases),"before_origin_transport_unlocalized")
            client=cls.__new__(cls)
            client.connection_made(None)
            with self.assertRaises(ValueError):
                await client.handshake(True)
            self.assertEqual(last_websocket_boundary(phases),"websocket_upgrade_started")
            await client.handshake(False)
            self.assertEqual(last_websocket_boundary(phases),"websocket_upgrade_accepted")
            self.assertEqual(last_websocket_boundary([]),"not_instrumented")
            with self.assertRaises(OfficialWebSocketRedirect):
                await client.handshake("redirect")
            self.assertEqual(last_websocket_boundary(phases),"websocket_redirect_refused")
            self.assertNotIn("example.invalid", str(phases))
            offsets=[p["offset_ms"] for p in phases]
            self.assertEqual(offsets, sorted(offsets))


class SnapshotProofTests(unittest.IsolatedAsyncioTestCase):
    async def test_body_and_phase_come_from_same_read_only_official_request(self):
        body = {"lastUpdateId":10,"bids":[["50","7"]],"asks":[["51","9"]]}
        held_path=[]
        async def runner(args):
            p,url=response_args(args)
            held_path.append(p)
            self.assertEqual(url, "https://data-api.binance.vision/api/v3/depth?symbol=BTCUSDT&limit=1000")
            self.assertEqual(args[:2],["curl","-q"])
            self.assertNotIn("--location",args)
            self.assertNotIn("--noproxy",args)
            p.write_text(json.dumps(body))
            return 0,b'{"response_code":200,"http_connect":200}\n',TRACE
        trace=[]
        r=await attributed_snapshot("BTCUSDT",1000,trace,runner=runner)
        self.assertEqual(r, body)
        self.assertFalse(held_path[0].exists())
        self.assertEqual(trace[0]["phase"],"https_response_ok")
        self.assertEqual(trace[0]["snapshot_body"],"unique_json_object")
        self.assertNotIn("lastUpdateId", str(trace))

    async def test_refusal_timeout_and_invalid_payload_fail_closed(self):
        cases = ((56,b'{"response_code":0,"http_connect":503}\n',SnapshotProxyRefusal),
                 (28,b'{"proxy_used":1}\n',TimeoutError),(0,b'{"response_code":302}\n',HTTPError),
                 (0,b'{"response_code":200}\n',ValueError))
        for code,out,exc in cases:
            async def runner(args):
                p,_=response_args(args)
                p.write_bytes(b'[]')
                return code,out,b""
            trace=[]
            with self.assertRaises(exc):
                await attributed_snapshot("ETHUSDT",1000,trace,runner=runner)
            self.assertEqual(len(trace),1)

    async def test_cancellation_kills_actual_child_without_retry(self):
        with TemporaryDirectory() as pattern:
            marker=Path(pattern)/"pid"
            t=asyncio.create_task(run_curl([sys.executable,"-c",
                          "import os, sys, time; open(sys.argv[1], 'w').write(str(os.getpid())); time.sleep(30)",
                          str(marker)]))
            for _ in range(100):
                if marker.exists() and marker.stat().st_size:
                    break
                await asyncio.sleep(.01)
            else:
                self.fail("child never started")
            pid=int(marker.read_text())
            t.cancel()
            with self.assertRaises(asyncio.CancelledError):
                await t
            with self.assertRaises(ProcessLookupError):
                os.kill(pid,0)


class MultiReconnectTests(unittest.IsolatedAsyncioTestCase):
    async def test_dont_count_nonadjacent_receipts_and_never_fake_success(self):
        seen=[]
        async def fixture(gates, seconds, **kwargs):
            seen.append(seconds)
            hold=len(seen)
            accepted = {"BTCUSDT": {"status":"verified_hold","forced_close_started":True,
                           "no_quote_after_disconnect":True,"generation":hold,
                           "first_valid_sequence":hold*10,"last_valid_sequence":hold*10+9,
                           "accepted_diffs":10,"quote_safety_violations":0,
                           "nonmonotonic_accepted_sequence":0}}
            return {"status":"finished", "symbols": accepted if hold!=2 else {}}
        with patch("binance_attributed_research.combined_hold",fixture):
            r=await attributed_run(("BTCUSDT",),(10,10,10,10),0,connect=lambda:None)
        self.assertEqual(seen,[10]*4)
        self.assertEqual(len(r["forced_blackouts"]),3)
        self.assertFalse(r["all_sessions_passed"])
        self.assertEqual(r["symbols"]["BTCUSDT"]["receipts"],3)
        self.assertEqual(r["symbols"]["BTCUSDT"]["adjacent_reconnects_verified"],1)

    async def test_observed_proxy_refusal_cuts_off_other_fetches_and_future_holds(self):
        calls=[]
        async def runner(args):
            calls.append(args[-1])
            return 56,b'{"response_code":0,"http_connect":503}\n',b""
        async def fixture(gates, seconds, *, snapshot, blocked, **kwargs):
            with self.assertRaises(SnapshotProxyRefusal):
                await snapshot("BTCUSDT")
            self.assertTrue(blocked.is_set())
            with self.assertRaisesRegex(RuntimeError,"shared route restricted"):
                await snapshot("ETHUSDT")
            return {"status":"blocked", "symbols":{}}
        with patch("binance_attributed_research.combined_hold", fixture):
            r=await attributed_run(("BTCUSDT","ETHUSDT"),(10,10,10),0,connect=lambda:None,runner=runner)
        self.assertEqual(len(calls),1)
        self.assertTrue(r["provider_or_proxy_restricted"])
        self.assertEqual(len(r["ordered_holds"]),1)
        self.assertEqual(r["ordered_holds"][0]["actual_rest_transports"][0]["connect_status"],503)

    async def test_invalid_hold_count_is_rejected_before_contact(self):
        for holds in ((), (10,)*5, (10,10,301)):
            with self.assertRaises(ValueError):
                await attributed_run(("BTCUSDT",),holds,0,connect=lambda: self.fail("unexpected connect"))


class SplitDeadlineTests(unittest.IsolatedAsyncioTestCase):
    async def test_split_keeps_same_connect_cap_host_proxy_and_payload_limit(self):
        from binance_attributed_research import rest_deadline
        seen = []
        async def fake(args):
            seen.append(args)
            body,_ = response_args(args)
            body.write_text('{"lastUpdateId":12}')
            return 0,b'{"response_code":200,"http_connect":200}\n',TRACE
        rows=[]
        for mode in ("legacy", "split"):
            self.assertEqual(await attributed_snapshot("BTCUSDT",1000,rows,runner=fake,
                                                     deadline_policy=mode),{"lastUpdateId":12})
        a,b = seen
        self.assertEqual(rest_deadline("legacy"), (11,11))
        self.assertEqual(rest_deadline("split"), (11,15))
        for args in (a,b):
            self.assertEqual(args[args.index("--connect-timeout")+1],"11")
            self.assertNotIn("--noproxy",args)
            self.assertNotIn("--location",args)
        self.assertEqual(a[-1],b[-1])
        for varying in ("--output","--max-time"):
            offset=a.index(varying)+1
            a[offset]=b[offset]
        self.assertEqual(a,b)
        self.assertEqual([r["deadline_policy"] for r in rows],["legacy","split"])
        self.assertEqual([r["deadline_evidence"] for r in rows],[None,None])

    async def test_timeout_reports_available_body_headroom_without_using_partial_bytes(self):
        trace=(TRACE.replace(b"03.000000",b"10.670000")
               .replace(b"03.001000",b"10.680000")
               .replace(b"03.002000",b"10.681000").split(b"12:00:03.003000")[0])
        async def fake(args):
            body,_ = response_args(args)
            body.write_text('{"lastUpdateId":12}')
            return 28,b'{"http_connect":200,"time_appconnect":10.680}\n',trace
        rows = []
        for mode in ("legacy", "split"):
            with self.assertRaises(TimeoutError):
                await attributed_snapshot("BTCUSDT",1000,rows,runner=fake,deadline_policy=mode)
        self.assertEqual([r["deadline_evidence"]["last_observed_boundary"] for r in rows],
                         ["request_sent_no_headers_observed"]*2)
        self.assertEqual([r["deadline_evidence"]["remaining_total_budget_after_tls_ms"] for r in rows],
                         [320,4320])

    async def test_invalid_policy_rejected_before_contact(self):
        for mode in ("auto","SPLIT",11,None):
            with self.assertRaisesRegex(ValueError,"unrecognized REST deadline"):
                await attributed_run(("BTCUSDT",),(10,),0,deadline_policy=mode,
                                     connect=lambda: self.fail("unexpected external action"))

    async def test_successful_split_snapshot_does_not_unlock_stale_diffs(self):
        from contextlib import asynccontextmanager
        from binance_combined_research import combined_hold
        from binance_live_smoke import ms_now
        from spot_feed import SpotDepthGate

        async def fake(args):
            body,_ = response_args(args)
            body.write_text('{"lastUpdateId":10,"bids":[["50","1"]],"asks":[["51","1"]]}')
            return 0,b'{"response_code":200,"http_connect":200,"time_appconnect":10.680}\n',TRACE

        seq = iter((10,11))
        async def recv():
            n=next(seq,None)
            if n is None:
                await asyncio.Event().wait()
            stamp = ms_now() - (10000 if n==11 else 0)
            return json.dumps({"stream":"btcusdt@depth@100ms","data":{"e":"depthUpdate","s":"BTCUSDT",
                                "E":stamp,"U":n,"u":n,"b":[],"a":[]}})
        @asynccontextmanager
        async def connect():
            yield SimpleNamespace(recv=recv)

        audit=[]
        async def snapshot(symbol):
            return await attributed_snapshot(symbol,1000,audit,runner=fake,deadline_policy="split")
        result = await asyncio.wait_for(combined_hold({"BTCUSDT":SpotDepthGate("BTCUSDT")}, .1,
                    connect=connect, snapshot=snapshot, blocked=asyncio.Event()), 1)
        self.assertEqual(audit[0]["phase"],"https_response_ok")
        self.assertEqual(result["symbols"]["BTCUSDT"]["status"],"stale_or_inconsistent_clock")
        self.assertEqual(result["symbols"]["BTCUSDT"]["accepted_diffs"],0)
        self.assertTrue(result["no_quotes_after_disconnect"]["BTCUSDT"])

class Stage22SnapshotSchemaTests(unittest.IsolatedAsyncioTestCase):
    async def test_http_success_does_not_allow_duplicate_snapshot_fields(self):
        async def runner(args):
            path, _ = response_args(args)
            path.write_bytes(b'{"lastUpdateId":10,"lastUpdateId":11,"bids":[],"asks":[]}')
            return 0, b'{"response_code":200,"http_connect":200}\n', TRACE
        audit = []
        with self.assertRaisesRegex(ValueError, "invalid official snapshot JSON"):
            await attributed_snapshot("BTCUSDT", 1000, audit, runner=runner)
        self.assertEqual(audit[0]["phase"], "https_response_ok")
        self.assertEqual(audit[0]["snapshot_body"], "invalid_json_object")
        self.assertNotIn("lastUpdateId", str(audit))
