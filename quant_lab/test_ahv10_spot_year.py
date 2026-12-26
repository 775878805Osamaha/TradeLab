"""Offline guards use synthetic inputs, without publishing the private script."""
from decimal import Decimal as D
from hashlib import sha256
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest
from unittest.mock import patch
from zipfile import ZipFile

import ahv10_spot_year as study
from ahv10_acceptance import AcceptanceError
from history_engine.schema import update_row_digest


class TestPinnedInput(unittest.TestCase):
    def setUp(self):
        self.root = Path(self.enterContext(TemporaryDirectory()))

    def test_wrong_source_fails_before_market(self):
        path = self.root / 'wrong.pine'
        path.write_bytes(b'changed bytes')
        with patch.object(study, '_read') as loader:
            with self.assertRaisesRegex(AcceptanceError, 'hash mismatch'):
                study.annual(path, self.root / 'btc', self.root / 'eth', study.FIXED)
            loader.assert_not_called()

    def test_archive_ambiguity_and_observer_rejected(self):
        path = self.root / 'archive.zip'
        with ZipFile(path, 'w') as archive:
            archive.writestr('a/private/ahv.pine', b'observer only')
        with self.assertRaisesRegex(AcceptanceError, 'hash mismatch'):
            study.original(path)
        with ZipFile(path, 'a') as archive:
            archive.writestr('b/private/ahv.pine', b'different version')
        with self.assertRaisesRegex(AcceptanceError, 'exactly one'):
            study.original(path)

    def test_protected_and_linked_paths_refused(self):
        path = self.root / 'HoldOut.pine'
        path.write_bytes(b'X')
        link = self.root / 'link'
        link.symlink_to(path)
        for candidate in (path, link):
            with self.assertRaisesRegex(AcceptanceError, 'protected path'):
                study.original(candidate)
        other = self.root / 'other'
        other.write_bytes(b'x')
        link.unlink()
        link.symlink_to(other)
        with self.assertRaisesRegex(AcceptanceError, 'regular local file'):
            study.original(link)

    @patch.object(study, 'YEAR', 2)
    def test_chart_continuity_and_hash(self):
        path = self.root / 'btc.csv'
        rows, digest = [], sha256()
        for i in range(2):
            t = study.START + study.STEP * i
            data = (t, t + study.STEP, '2', '4', '1', '3', '0')
            rows.append(','.join(map(str, data)) + '\n')
            update_row_digest(digest, data)
        pin = digest.hexdigest()
        path.write_text(''.join(rows))
        self.assertEqual(len(study._read(path, pin)), 2)
        with self.assertRaises(AcceptanceError):
            study._read(path, '0' * 64)
        for payload in (rows[0], rows[0] * 2, ''.join(rows) + rows[-1], ''.join(reversed(rows))):
            path.write_text(payload)
            with self.assertRaises(AcceptanceError):
                study._read(path, pin)

    @patch.object(study, 'YEAR', 1)
    def test_peer_inclusive_end_and_price_domain(self):
        path = self.root / 'eth.csv'
        def read(end, price='3'):
            raw = f'{study.START},2,4,1,{price},6,{end},3,1,0,0,0\n'.encode()
            path.write_bytes(raw)
            return study._read(path, sha256(raw).hexdigest(), peer=True)
        end = study.START + study.STEP - 1
        self.assertEqual(read(end)[0].time_close, end + 1)
        with self.assertRaises(AcceptanceError):
            read(end + 1)
        with self.assertRaises(ValueError):
            read(end, '5')


class TestClosedAnalytics(unittest.TestCase):
    def test_previous_hour_oracle_cannot_move_with_current_hour(self):
        bars = [study.Bar(i, i + 1, 10, 20, 9, 12, 1) for i in range(4)]
        first = study._directions(bars)
        bars[-1] = study.Bar(3, 4, 1, 2, 1, 2, 7)
        changed = study._directions(bars)
        self.assertEqual(first[:2], [None, 1])
        self.assertEqual(first[:-1], changed[:-1])
        self.assertNotEqual(first[-1], changed[-1])

    def test_leg_resampling_refuses_short_and_preserves_constant(self):
        self.assertIsNone(study._bootstrap([D(1)] * 39))
        draws = study._bootstrap([D('-1.75')] * 47)
        for k in ('mean_leg_p05', 'mean_leg_p50', 'mean_leg_p95'):
            self.assertEqual(draws[k], D('-1.75'))

    def test_bootstrap_with_partial_final_block_reproducible(self):
        rows = list(map(D, range(-25, 26)))
        a = study._bootstrap(rows)
        self.assertEqual(a, study._bootstrap(rows))
        self.assertLess(a['mean_leg_p05'], a['mean_leg_p50'])
        self.assertLess(a['mean_leg_p50'], a['mean_leg_p95'])


class TestPublishedCandles(unittest.TestCase):
    def setUp(self):
        from io import BytesIO
        import ahv10_spot_market as market
        self.market = market
        self.enterContext(patch.object(market, 'YEAR', 1))
        t = study.START
        digest = sha256()
        update_row_digest(digest, (t, t + study.STEP, '10', '12', '8', '9', '0.3'))
        self.enterContext(patch.object(market, 'CHART_SHA', digest.hexdigest()))
        self.local = f'{t},{t + study.STEP},10,12,8,9,0.3\n'.encode()
        self.remote = f'{t},10.0,12.000,8.0,9,0.30000000,{t + study.STEP - 1},1,1,1,1,0\n'.encode()
        self.stream = BytesIO

    def compare(self, a, b):
        return list(self.market._rows(self.stream(a), self.stream(b)))

    def test_normalization_does_not_round(self):
        self.assertEqual(self.compare(self.local, self.remote)[0].volume, '0.3')
        with self.assertRaisesRegex(ValueError, 'first BTCUSDT 3m mismatch'):
            self.compare(self.local, self.remote.replace(b'0.30000000', b'0.30000001'))

    def test_both_modified_still_requires_approved_pin(self):
        with self.assertRaisesRegex(ValueError, 'unapproved BTCUSDT'):
            self.compare(self.local.replace(b'0.3', b'0.4'), self.remote.replace(b'0.3', b'0.4'))

    def test_extra_and_partial_bars_rejected(self):
        with self.assertRaisesRegex(ValueError, 'extra bar'):
            self.compare(self.local, self.remote + self.remote)
        with self.assertRaisesRegex(ValueError, 'missing'):
            self.compare(self.local, self.remote[:18])


class TestStudyPresentation(unittest.TestCase):
    def setUp(self):
        from calendar import monthrange
        months = {f'2025-{i:02d}': dict(rows=480 * monthrange(2025, i)[1], start='80000',
                                       end='80000', price_return_pct='0')
                  for i in range(1, 13)}
        months['2025-12'].update(end='82240', price_return_pct='2.8')
        self.market = dict(bars=175200, matches=175200, m3_sha256=study.CHART_SHA,
                           scope='public_BTCUSDT_spot_market_only_no_strategy',
                           minimum_low='76000', price_return_pct='2.800',
                           daily_sample_sd_pct='3.00', daily_returns=365,
                           months=months, first_open='80000', last_close='82240',
                           max_drawdown_pct_m3_mark='2.5', positive_days=181,
                           private_debug='never copy this')
        self.result = dict(
            schema='tradelab.ahv10.btc2025.m3.v1', profile=study.FIXED,
            source_sha256=study.PIN['source'], m3_rows_sha256=study.CHART_SHA,
            peer_csv_sha256=study.PEER_SHA, rows=study.YEAR, prefix_check=480,
            study='public_spot_development_no_external_warmup', holdout_read=False,
            execution_allowed=False, native_equivalence=False, timeline_sha256='1' * 64,
            broker_assumptions=dict(initial_capital=10000, fixed_units=1, equity_percent=None,
                                    margin_percent=100, tick='0.01', contract='0.00001',
                                    fees_pct=0, slip_ticks=0, same_node_exit_priority='bracket',
                                    margin_substep_clip='0.00001'),
            realized=dict(net='0', closes=0), end_equity='10000', open_pnl='0',
            max_drawdown_pct_at_close='0', requested_entries=3, entry_requests_without_fill=3,
            fills=0, margin_events=0, private_debug='never copy this')

    def test_missing_does_not_become_zero_and_debug_fields_stay_private(self):
        from ahv10_spot_report import snapshot
        out = snapshot(self.market, fixed=self.result)
        self.assertIn('"sensitivity":null', out)
        self.assertIn('"fills":0', out)
        self.assertNotIn('never copy this', out)
        self.assertNotIn('private_debug', out)

    def test_profile_swap_holdout_and_incomplete_scope_rejected(self):
        from ahv10_spot_report import snapshot
        with self.assertRaises(AcceptanceError):
            snapshot(self.market, sensitivity=self.result)
        for mutation in (dict(rows=1), dict(holdout_read=True), dict(execution_allowed=True),
                         dict(native_equivalence=True), dict(prefix_check=0),
                         dict(m3_rows_sha256='a' * 64), dict(end_equity='20000'),
                         dict(open_pnl='NaN'), dict(fills=-1)):
            with self.assertRaises(AcceptanceError):
                snapshot(self.market, fixed=self.result | mutation)

    def test_unfunded_default_entry_cannot_be_published_as_filled(self):
        from ahv10_spot_report import snapshot
        modified = self.result | dict(fills=1, entry_requests_without_fill=2)
        with self.assertRaisesRegex(AcceptanceError, 'fixed-size fill'):
            snapshot(self.market, fixed=modified)

    def test_months_must_chain_to_the_year_in_order_without_rounding(self):
        from ahv10_spot_report import snapshot
        months = self.market['months']
        self.assertIn('"monthly_pct":["0"', snapshot(self.market))
        for change in (dict(rows=13441), dict(start='79999.9999'), dict(end='80001'),
                       dict(price_return_pct='0.000000001')):
            mutated = months | {'2025-02': months['2025-02'] | change}
            with self.assertRaises(AcceptanceError):
                snapshot(self.market | dict(months=mutated))
        for change in (dict(last_close='82241'), dict(price_return_pct='2.80000001'),
                       dict(positive_days=366), dict(minimum_low='100')):
            with self.assertRaises(AcceptanceError):
                snapshot(self.market | change)

    def test_no_fills_never_imply_partial_profit_or_margin_event(self):
        from ahv10_spot_report import snapshot
        for mutation in (dict(entry_requests_without_fill=4), dict(entry_requests_without_fill=2),
                         dict(open_pnl='1', end_equity='10001'), dict(margin_events=1),
                         dict(realized=dict(net='0', closes=1)),
                         dict(max_drawdown_pct_at_close='0.1')):
            with self.assertRaises(AcceptanceError):
                snapshot(self.market, fixed=self.result | mutation)


class TestCounterfactual(unittest.TestCase):
    def test_profiles_can_be_requalified_separately_after_engine_change(self):
        import ahv10_spot_causality as probes
        with self.assertRaisesRegex(AcceptanceError, 'unsupported'):
            probes.check('absent', 'btc', 'eth', profile='unverified')
        with patch.object(probes, 'original', return_value='x'), \
             patch.object(probes, '_read', return_value=[]), \
             patch.object(probes, '_check', return_value={}) as check:
            probes.check('absent', 'btc', 'eth', profile=study.FIXED)
            self.assertEqual([args.args[3] for args in check.call_args_list], [study.FIXED] * 2)


    def test_change_is_local_and_later_trace_must_diverge(self):
        import ahv10_spot_causality as probes
        bars = tuple(study.Bar(i, i + 1, 2, 3, 1, 2, 7) for i in range(6))
        mutated = probes._shock(bars, 4)
        self.assertEqual(mutated[:4], bars[:4])
        self.assertEqual(mutated[5], bars[5])
        self.assertEqual((bars[4].high, mutated[4].high), (3, 6))
        stable = {'prefixes': {4: 'a', 5: 'b'}}
        future_leak = {'prefixes': {4: 'x', 5: 'c'}}
        with patch.object(probes, '_replay', return_value=stable):
            with self.assertRaisesRegex(AcceptanceError, 'did not reach'):
                probes._check('', bars, bars, study.FIXED, 4)
        with patch.object(probes, '_replay', side_effect=[stable, future_leak]):
            with self.assertRaisesRegex(AcceptanceError, 'changed a previous close'):
                probes._check('', bars, bars, study.FIXED, 4)
