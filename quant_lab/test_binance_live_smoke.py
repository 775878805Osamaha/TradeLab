import asyncio
from contextlib import asynccontextmanager
import json
import unittest

from binance_live_smoke import probe


class Stream:
    def __init__(self, seq, stamp):
        self.seq=seq
        self.stamp=stamp
    async def recv(self):
        event={"e":"depthUpdate","s":"BTCUSDT","E":self.stamp,
               "U":self.seq,"u":self.seq,"b":[["99","2"]],"a":[]}
        return json.dumps(event)


class ProbeTest(unittest.TestCase):
    def test_two_sessions_require_fresh_snapshots(self):
        session=[]
        snapshots=[]
        @asynccontextmanager
        async def transport():
            session.append(len(session)+1)
            yield Stream(10+session[-1],1000)
        async def snapshot():
            snapshots.append(session[-1])
            return {"lastUpdateId":9+session[-1],"bids":[["99","1"]],
                    "asks":[["101","2"]]}
        r=asyncio.run(probe(connect=transport,snapshot=snapshot,clock=lambda:1001))
        self.assertEqual(snapshots,[1,2])
        self.assertTrue(r["reconnect_verified"])
        self.assertTrue(r["after_forced_close_quote_blocked"])
        self.assertFalse(r["live_trading"])

    def test_network_failure_is_not_reconnect_evidence(self):
        @asynccontextmanager
        async def transport():
            raise TimeoutError
            yield
        async def snapshot():
            raise TimeoutError
        r=asyncio.run(probe(connect=transport,snapshot=snapshot,clock=lambda:1001))
        self.assertEqual(r["first"]["stage"],"ws_handshake")
        self.assertEqual(r["rest_independent"]["error"],"timeout")
        self.assertIsNone(r["reconnect"])
        self.assertIsNone(r["after_forced_close_quote_blocked"])
        self.assertTrue(r["probe_ended_without_quote"])
        self.assertFalse(r["reconnect_verified"])

    def test_snapshot_must_bridge_before_success(self):
        @asynccontextmanager
        async def transport():
            yield Stream(19,1000)
        async def snapshot():
            return {"lastUpdateId":10,"bids":[["99","1"]],"asks":[["101","2"]]}
        status=asyncio.run(probe(connect=transport,snapshot=snapshot,
                                  clock=lambda:1001))
        self.assertEqual(status["first"]["error"],"sequence_gap")
        self.assertFalse(status["reconnect_verified"])
