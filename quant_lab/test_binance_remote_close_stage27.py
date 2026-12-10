"""Actual order-book gates over deterministic transport and REST doubles."""

import asyncio
from contextlib import asynccontextmanager
import unittest
from unittest.mock import patch

from binance_attributed_research import attributed_run
from binance_combined_research import combined_hold
from binance_live_smoke import ms_now
from spot_feed import SpotDepthGate
from test_binance_combined_research import depth, frame


# The WS diagnostic profile is optional in CI. Its public exception
# class name is the one returned by the sanitized issue() boundary.
class ConnectionClosedOK(ConnectionError):
    pass


class PrematureCloseTests(unittest.IsolatedAsyncioTestCase):
    async def audit(self, *, recover, fail):
        symbols = ('BTCUSDT', 'ETHUSDT')
        seq = dict(zip(symbols, (100, 1000)))
        gates = {s: SpotDepthGate(s) for s in symbols}
        opens, finished, missed, before_pause = [], [], [], []
        tick = 0

        @asynccontextmanager
        async def connect():
            failed_wire = not opens
            opens.append(True)
            try:
                async def recv():
                    nonlocal tick
                    await asyncio.sleep(.003)
                    if failed_wire and not missed and all(g.quote(now_ms=ms_now()) for g in gates.values()):
                        missed.append({s: g.last_published_sequence for s, g in gates.items()})
                        if fail == 'clean-close':
                            raise ConnectionClosedOK()
                        if fail == 'bad-payload':
                            return b'{'
                        missed.clear()
                    s = symbols[tick % 2]
                    tick += 1
                    seq[s] += 1
                    return frame(s, seq[s])
                yield type('Socket', (), {'recv': staticmethod(recv)})()
            finally:
                finished.append(all(g.quote(now_ms=ms_now()) is None for g in gates.values()))

        async def snapshot(symbol, *_args, **_kwargs):
            return depth(seq[symbol])

        async def short_hold(actual, _secs, **kwargs):
            self.assertEqual(set(actual), set(gates))
            gates.update(actual)
            return await combined_hold(gates, .2, **kwargs)

        async def pause(seconds):
            self.assertEqual(seconds, 1)
            before_pause.append(all(g.quote(now_ms=ms_now()) is None for g in gates.values()))

        with (patch('binance_attributed_research.combined_hold', side_effect=short_hold),
              patch('binance_attributed_research.attributed_snapshot', side_effect=snapshot)):
            report = await attributed_run(symbols, (10,), 0, connect=connect, pause=pause,
                                          recover_once=recover)
        self.assertTrue(all(finished))
        return report['ordered_holds'][0], opens, missed, before_pause

    async def test_fence_and_recover_remote_normal_close_only_when_opted_in(self):
        cold, opens, _, pauses = await self.audit(recover=False, fail='clean-close')
        self.assertEqual(len(opens), 1)
        self.assertEqual(pauses, [])
        self.assertEqual(cold['error']['error'], 'ConnectionClosedOK')
        self.assertTrue(cold['wire_failure_fence']['all_quotes_revoked'])

        warm, opens, observed, pauses = await self.audit(recover=True, fail='clean-close')
        self.assertEqual(len(opens), 2)
        self.assertEqual(pauses, [True])
        self.assertEqual(warm['status'], 'finished')
        recovery = warm['recovery_attempt']
        self.assertEqual(recovery['first']['wire_failure_fence']['watermarks'], observed[0])
        self.assertEqual(recovery['prior_watermarks'], observed[0])
        self.assertEqual(recovery['first']['error']['error'], 'ConnectionClosedOK')
        self.assertEqual(set(recovery['observed_wire_loss_to_fresh_quote_ms']), set(observed[0]))
        for symbol, session in warm['symbols'].items():
            self.assertEqual(session['status'], 'verified_hold')
            self.assertGreater(session['first_valid_sequence'], observed[0][symbol])
            self.assertEqual(session['quote_safety_violations'], 0)

    async def test_protocol_fault_is_fenced_but_not_retried(self):
        result, opens, _, pauses = await self.audit(recover=True, fail='bad-payload')
        self.assertEqual(len(opens), 1)
        self.assertEqual(pauses, [])
        self.assertTrue(result['wire_failure_fence']['all_quotes_revoked'])
        self.assertEqual(result['error']['error'], 'CombinedProtocolError')

    async def test_planned_close_is_not_a_wire_failure_or_reacquisition(self):
        result, opens, _, pauses = await self.audit(recover=True, fail='none')
        self.assertEqual(len(opens), 1)
        self.assertEqual(pauses, [])
        self.assertNotIn('wire_failure_fence', result)
        self.assertEqual(result['status'], 'finished')
