"""Transient REST failure recovery stays on the original Binance wire."""

import asyncio
from contextlib import asynccontextmanager
import unittest
from urllib.error import HTTPError

from binance_combined_research import combined_hold
from binance_live_smoke import ms_now
from test_binance_combined_research import depth, frame, gates


class SameWireRestRepairTest(unittest.IsolatedAsyncioTestCase):
    async def exercise(self, *, enabled=True, failure='timeout'):
        orderbooks = gates()
        seq = {'BTCUSDT': 100, 'ETHUSDT': 1000}
        counters = dict.fromkeys(seq, 0)
        btc, eth = orderbooks.values()
        assertions, tickets, opens = [], [], []
        n = 0
        last_pre_failure = None

        async def recv():
            nonlocal n
            await asyncio.sleep(.002)
            symbol = tuple(seq)[n % 2]
            n += 1
            seq[symbol] += 1
            return frame(symbol, seq[symbol])

        @asynccontextmanager
        async def connect():
            opens.append(True)
            yield type('Socket', (), {'recv': staticmethod(recv)})()

        async def snapshot(symbol):
            nonlocal last_pre_failure
            counters[symbol] += 1
            if symbol == 'BTCUSDT':
                if counters[symbol] > 2:
                    await asyncio.sleep(.018)  # Allow peer publication during repair.
                q = eth.quote(now_ms=ms_now())
                assertions.append((btc.quote(now_ms=ms_now()), eth.generation,
                                   q.sequence if q else None, seq[symbol]))
                if counters[symbol] <= 2:
                    if failure == 'rate_limit':
                        raise HTTPError('https://example.invalid', 429, '', {}, None)
                    if failure == 'malformed':
                        raise ValueError('unexpected payload')
                    last_pre_failure = seq[symbol]
                    raise TimeoutError('temporary fault')
            return depth(seq[symbol])

        def ticket():
            tickets.append(True)
            return len(tickets) == 1

        blocked = asyncio.Event()
        report = await asyncio.wait_for(combined_hold(
            orderbooks, .42, connect=connect, snapshot=snapshot, blocked=blocked,
            take_symbol_repair=ticket, repair_rest=enabled,
        ), timeout=3)
        self.assertEqual(opens, [True])
        self.assertTrue(all(report['no_quotes_after_disconnect'].values()))
        self.assertTrue(all(a[0] is None for a in assertions))
        return report, counters, assertions, tickets, last_pre_failure

    async def test_rest_retry_starts_fresh_generation_without_resetting_peer(self):
        report, counts, observed, tickets, before = await self.exercise()
        self.assertEqual(counts, {'BTCUSDT': 3, 'ETHUSDT': 1})
        self.assertEqual(tickets, [True])
        btc, eth = report['symbols'].values()
        self.assertEqual(btc['status'], 'verified_hold')
        self.assertEqual(eth['status'], 'verified_hold')
        self.assertEqual(btc['same_wire_repair']['trigger'], 'exhausted_transient_rest_bootstrap')
        self.assertNotEqual(btc['same_wire_repair']['first']['generation'], btc['generation'])
        self.assertGreater(btc['first_valid_sequence'], before)
        self.assertGreaterEqual(btc['snapshot_sequence_floor'], before)
        self.assertEqual(observed[-1][1], observed[-2][1])
        self.assertGreater(observed[-1][2], observed[-2][2])
        self.assertEqual(btc['nonmonotonic_accepted_sequence'], 0)
        self.assertEqual(btc['quote_safety_violations'], 0)

    async def test_default_neither_retries_exhausted_bootstrap_nor_resets_peer(self):
        report, counts, _, tickets, _ = await self.exercise(enabled=False)
        self.assertEqual(counts, {'BTCUSDT': 2, 'ETHUSDT': 1})
        self.assertEqual(tickets, [])
        self.assertEqual(report['symbols']['BTCUSDT']['status'], 'transport_or_gate_blocked')
        self.assertEqual(report['symbols']['ETHUSDT']['status'], 'verified_hold')

    async def test_rate_limit_and_malformed_payload_never_take_repair_ticket(self):
        for cause in ('rate_limit', 'malformed'):
            with self.subTest(cause=cause):
                report, counts, _, tickets, _ = await self.exercise(failure=cause)
                self.assertEqual(counts['BTCUSDT'], 1)
                self.assertEqual(tickets, [])
                if cause == 'rate_limit':
                    self.assertTrue(report['provider_restriction_observed'])
