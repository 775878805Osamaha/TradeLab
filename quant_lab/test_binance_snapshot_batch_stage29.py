import asyncio
from contextlib import asynccontextmanager
import json
from pathlib import Path
import unittest

from binance_attributed_research import attributed_run, parse_depth_response, project_curl
from binance_combined_research import subscription_names
from binance_live_smoke import MAX_BYTES, ms_now
from binance_snapshot_batch import SnapshotBatch, paired_depth
from test_binance_combined_research import depth, frame

SYMBOLS = ('BTCUSDT', 'ETHUSDT')


def inspect_request(args):
    paths = [Path(args[i+1]) for i, x in enumerate(args) if x == '--output']
    urls = [x for x in args if x.startswith('https://')]
    return paths, urls


def result(i, url, *, status=200, conn=4, code=0):
    return json.dumps({"urlnum": i, "url_effective": url, "exitcode": code,
                       "response_code": status, "http_connect": 200,
                       "http_version": "2", "conn_id": conn,
                       "num_connects": int(i == 0)}).encode() + b'\t\n'


class TransportTests(unittest.IsolatedAsyncioTestCase):
    async def read(self, runner):
        audit = []
        values = await paired_depth(SYMBOLS, 1000, audit, runner=runner, project=project_curl,
                                    parse=parse_depth_response, validate=subscription_names,
                                    ms_now=ms_now, max_bytes=MAX_BYTES,
                                    connect_seconds=11, total_seconds=11, policy='legacy')
        return values, audit

    async def test_completion_order_and_numeric_transport_receipts(self):
        async def runner(args):
            paths, urls = inspect_request(args)
            self.assertEqual(len(paths), 2)
            for flags in ('--connect-timeout', '--max-time'):
                self.assertEqual([args[i+1] for i, v in enumerate(args) if v == flags], ['11','11'])
            self.assertNotIn('--location', args)
            self.assertNotIn('--noproxy', args)
            paths[0].write_text(json.dumps(depth(110)))
            paths[1].write_text(json.dumps(depth(220)))
            trace = (b'09:00:00.000001 [0-4] > CONNECT ignored.invalid:443 HTTP/1.1\n'
                     b'09:00:00.000002 [0-4] < HTTP/1.1 200 Connection established\n'
                     b'09:00:00.000003 [1-4] > GET /api/v3/depth?private HTTP/2\n'
                     b'09:00:00.000004 [1-4] < HTTP/2 200 OK\n')
            return 0, result(1, urls[1]) + result(0, urls[0]), trace

        values, audit = await self.read(runner)
        self.assertEqual([x["lastUpdateId"] for x in values.values()], [110,220])
        self.assertEqual([x['conn_id'] for x in audit], [4,4])
        self.assertEqual([x['num_connects'] for x in audit], [1,0])
        self.assertEqual(audit[0]['phase_events'][-1]['step'], 'proxy_connect_response')
        self.assertEqual(audit[1]['phase_events'][0]['step'], 'target_get_request')
        self.assertNotIn('private', str(audit))
        self.assertNotIn('ignored.invalid', str(audit))

    async def test_missing_duplicate_or_mismatched_peer_fences_both(self):
        for corrupt in ('missing', 'duplicate', 'wrong_url'):
            with self.subTest(corrupt=corrupt):
                async def runner(args):
                    paths, urls = inspect_request(args)
                    paths[0].write_text(json.dumps(depth(123)))
                    result0 = result(0, urls[0])
                    other = {'missing': b'', 'duplicate': result0,
                             'wrong_url': result(1, urls[0])}[corrupt]
                    return 0, result0 + other, b''
                values, _ = await self.read(runner)
                self.assertTrue(all(isinstance(x, ValueError) for x in values.values()))

    async def test_missing_first_event_does_not_start_paired_rest(self):
        requests = []
        async def single(symbol):
            requests.append(symbol)
            return symbol
        async def pair(symbols):
            self.fail('paired REST cannot run without both first events')
        batch = SnapshotBatch(SYMBOLS, single, pair, wait_seconds=0)
        self.assertEqual(await batch.get(SYMBOLS[0]), 'BTCUSDT')
        self.assertEqual(requests, ['BTCUSDT'])
        await batch.close()

    async def test_timeout_after_batch_arrival_cancels_without_late_publication(self):
        active = asyncio.Event()
        cancelled = asyncio.Event()
        async def single(symbol):
            self.fail('pair should have both callers')
        async def pair(symbols):
            try:
                active.set()
                await asyncio.Event().wait()
            finally:
                cancelled.set()
        batch = SnapshotBatch(SYMBOLS, single, pair, wait_seconds=1)
        consumers = asyncio.gather(*(batch.get(s) for s in SYMBOLS))
        await asyncio.wait_for(active.wait(), .2)
        consumers.cancel()
        with self.assertRaises(asyncio.CancelledError):
            await consumers
        await batch.close()
        self.assertTrue(cancelled.is_set())


class GateIntegrationTests(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, fault):
        sequence = [100, 1000]
        first_events = []
        attempts = []
        async def recv():
            await asyncio.sleep(.003)
            i = len(first_events) % 2
            first_events.append(i)
            sequence[i] += 1
            return frame(SYMBOLS[i], sequence[i])

        @asynccontextmanager
        async def connect():
            yield type('Wire', (), {'recv': staticmethod(recv)})()

        async def runner(args):
            paths, urls = inspect_request(args)
            attempts.append(urls)
            self.assertIn(0, first_events)
            self.assertIn(1, first_events)
            if len(urls) == 2:
                paths[0].write_text(json.dumps(depth(0 if fault == 'stale' else sequence[0])))
                paths[1].write_text(json.dumps(depth(sequence[1])))
                return 0, result(0, urls[0]) + result(1, urls[1], status=429 if fault == 'limit' else 200), b''
            self.assertIn('BTCUSDT', urls[0])
            paths[0].write_text(json.dumps(depth(sequence[0])))
            return 0, b'{"response_code":200,"http_connect":200}\n', b''

        report = await asyncio.wait_for(attributed_run(
            SYMBOLS, [10], 0, connect=connect, runner=runner, recover_once=True,
            paired_snapshot=True), 15)
        return report, attempts

    async def test_old_paired_snapshot_is_never_published_and_one_standard_retry_recovers(self):
        report, requests = await self.exercise('stale')
        self.assertTrue(report['all_sessions_passed'])
        self.assertEqual([len(x) for x in requests], [2,1])
        h = report['ordered_holds'][0]
        btc = h['symbols']['BTCUSDT']
        self.assertEqual(btc['snapshot_attempts'][0]['failure']['error'], 'SnapshotBehindStream')
        self.assertGreaterEqual(btc['first_valid_sequence'], btc['snapshot_sequence_floor'])
        self.assertTrue(all(h['no_quotes_after_disconnect'].values()))
        for row in h['symbols'].values():
            self.assertEqual(row['quote_safety_violations'], 0)
            self.assertEqual(row['nonmonotonic_accepted_sequence'], 0)

    async def test_rate_limit_fences_successful_peer_and_forbids_retry(self):
        report, requests = await self.exercise('limit')
        self.assertTrue(report['provider_or_proxy_restricted'])
        self.assertEqual([len(x) for x in requests], [2])
        h = report['ordered_holds'][0]
        self.assertTrue(all(h['no_quotes_after_disconnect'].values()))
        self.assertFalse(any(x['accepted_diffs'] for x in h['symbols'].values()))
