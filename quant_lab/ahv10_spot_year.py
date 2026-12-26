"""Private, offline Linux reproduction of the pinned 2025 BTCUSDT M3 study.

No network, provider, secrets, application route or general-purpose script runner.
Two broker profiles, never pooled. No local source text or trade tape in output.
"""
from __future__ import annotations

import argparse
from decimal import Decimal as D
from hashlib import sha256
import json
import os
from pathlib import Path
from random import Random
from statistics import median
import sys
from zipfile import ZipFile

from ahv10_acceptance import PIN, require
from ahv10_acceptance_metrics import ledger_metrics
from pine_equity_sizing import EquityPercentSizing
from pine_margin import MarginPolicy
from pine_runtime import Bar, PineRuntime
from pine_strategy import MarketOrder
from scenario_history import aggregate

BTC = 'BINANCE:BTCUSDT'
ETH = 'BINANCE:ETHUSDT'
START = 1735689600000
STEP = 180_000
YEAR = 175_200
CHART_SHA = '74a075b608a8c175f6b40ec11dbdae2ba96cc9a1c0bc71516f54381897d97a0a'
PEER_SHA = 'f486b020097ba6ba959f84e429319ea3a741d909f3e82b052b02f397efc9ee2b'
EQUITY = 'equity_sensitivity'
FIXED = 'source_defaults'


def _local(path):
    path = Path(path)
    require(not any('holdout' in x.lower() for x in (*path.parts, *path.resolve().parts)),
            'protected path refused')
    require(not path.is_symlink() and path.is_file() and path.stat().st_nlink == 1,
            'regular local file required')
    require(not path.resolve().is_relative_to(Path(__file__).resolve().parents[1]),
            'private inputs must stay outside the checkout')
    return path


def original(path):
    """Read only the original Pine member. No extraction or code from the ZIP."""
    path = _local(path)
    if path.suffix.lower() == '.zip':
        require(path.stat().st_size < 8 << 20, 'oversize private capture')
        with ZipFile(path) as archive:
            members = [x for x in archive.infolist() if x.filename.endswith('/private/ahv.pine')]
            require(len(members) == 1 and 0 < members[0].file_size <= 128 << 10,
                    'expected exactly one bounded source member')
            payload = archive.read(members[0])
    else:
        require(path.stat().st_size <= 128 << 10, 'oversize source')
        payload = path.read_bytes()
    require(sha256(payload).hexdigest() == PIN['source'], 'original strategy hash mismatch')
    return payload.decode('utf-8')


def _directions(hours):
    """Independent prior-hour HA oracle. No current hour value at the open."""
    result = [None]
    prior = None
    for bar in hours:
        op = (bar.open + bar.close) / 2 if prior is None else sum(prior) / 2
        close = (bar.open + bar.high + bar.low + bar.close) / 4
        result.append((close > op) - (close < op))
        prior = op, close
    return result


def _bootstrap(values):
    """Seeded circular blocks of consecutive closed legs, including partial exits."""
    n, size = len(values), 8
    if n < size * 5:
        return None
    rng = Random(406)
    blocks = [sum(values[(i + j) % n] for j in range(size)) for i in range(n)]
    full, tail = divmod(n, size)
    draws = []
    for _ in range(512):
        total = sum(blocks[rng.randrange(n)] for _ in range(full))
        start = rng.randrange(n)
        total += sum(values[(start + j) % n] for j in range(tail))
        draws.append(total / n)
    draws.sort()
    return dict(seed=406, draws=len(draws), block_legs=size, mean_leg_p05=draws[25],
                mean_leg_p50=median(draws), mean_leg_p95=draws[486],
                scope='descriptive_closed_legs_not_independent_positions_or_prediction')


def _replay(source, chart, peer, profile, *, progress, cutoffs=()):
    require(sha256(source.encode()).hexdigest() == PIN['source'], 'source changed')
    require(profile in (FIXED, EQUITY), 'unrecognized broker profile')
    require(len(chart) == len(peer) and len(chart) > 0 and len(chart) % 20 == 0,
            'incomplete chart or peer hour')
    require(chart[0].time % 3_600_000 == 0, 'misaligned UTC hour')
    for i, (btc, eth) in enumerate(zip(chart, peer)):
        start = chart[0].time + i * STEP
        require(btc.time == eth.time == start and btc.time_close == eth.time_close == start + STEP,
                'chart and peer must be contiguous')
    hours = tuple(aggregate(chart, 20))
    reference = _directions(hours)
    equity_sizing = profile == EQUITY
    engine = PineRuntime(
        source, chart_symbol=BTC, chart_timeframe='3', chart_standard=True,
        observed_feeds={(BTC, '3'): chart, (BTC, '60'): hours, (ETH, '3'): peer},
        exchange_timezone='UTC', symbol_type='crypto', symbol_mintick=.01,
        symbol_pointvalue=1, right_visible_bar_time=chart[0].time,
        allow_future=False, audit_strategy=True, audit_requests=True,
        verified_protective_stop_grid=True, verified_bracket_limit_float_noise=True,
        diagnostic_equity_sizing=EquityPercentSizing(100, '0.00001') if equity_sizing else None,
        margin_policy=MarginPolicy(100, 100, '0.00001', substep_clip='0.00001',
                                   same_node_exit_priority='bracket'),
    )
    cfg = engine.broker.config
    require(cfg.initial_capital == 10000 and cfg.default_qty == 1 and cfg.process_orders_on_close
            and cfg.commission_percent == cfg.slippage_ticks == 0, 'unexpected broker settings')
    digest, prefixes, returns = sha256(), {}, []
    total_fills = entries = rejected = margins = 0
    peak, max_dd, max_pct = D(10000), D(0), D(0)
    for i, bar in enumerate(chart):
        engine.step(bar)
        audit = engine.last_request_receipts
        require(len(audit) == 7 and not engine.last_request_receipts_truncated
                and not engine.last_unavailable_requests, 'request trace incomplete')
        htf = audit[4]
        require(htf.requested_symbol == BTC and htf.requested_timeframe == '60'
                and htf.lookahead == 'on' and htf.offset == 1
                and htf.returned == reference[i // 20], 'prior closed hour differs')
        require(all(r.lookahead == 'off' and r.requested_timeframe == '3'
                    and r.requested_symbol == (BTC if j < 4 else ETH)
                    and not r.active_final_value_is_not_developing
                    for j, r in enumerate(audit) if j != 4), 'unexpected chart or peer request')
        require((audit[5].returned, audit[6].returned) == (peer[i].high, peer[i].low),
                'peer bar differs')
        receipt = engine.last_strategy_receipt
        s = receipt.post_fill
        requests = tuple(x for x in receipt.evaluation.pending
                         if isinstance(x, MarketOrder) and x.action == 'entry')
        entries += len(requests)
        rejected += int(bool(requests) and not any(x.action == 'entry' for x in s.fills))
        total_fills += len(s.fills)
        margins += len(s.margin_events)
        returns.extend(x.net_profit for x in s.new_closed)
        peak = max(peak, s.equity)
        max_dd = max(max_dd, peak - s.equity)
        max_pct = max(max_pct, (peak - s.equity) / peak * 100)
        # Hash every confirmed market input returned to Pine and broker observation.
        digest.update(repr((bar.time, tuple(r.returned for r in audit), requests, s)).encode() + b'\n')
        if i + 1 in cutoffs:
            prefixes[i + 1] = digest.hexdigest()
        if (i + 1) % 2400 == 0:
            progress(i + 1)
    require(engine.count == len(chart) and s.closed_count == len(returns), 'partial execution')
    metrics = ledger_metrics(returns)
    require(metrics['net'] == s.netprofit and s.equity == D(10000) + s.netprofit + s.openprofit,
            'unreconciled broker evidence')
    return dict(rows=engine.count, profile=profile, requested_entries=entries,
                entry_requests_without_fill=rejected, fills=total_fills, margin_events=margins,
                end_equity=s.equity, open_pnl=s.openprofit, realized=metrics,
                max_drawdown_at_close=max_dd, max_drawdown_pct_at_close=max_pct,
                bootstrap=_bootstrap(returns), timeline_sha256=digest.hexdigest(), prefixes=prefixes)


def _read(path, expected_sha, *, peer=False):
    from history_engine.schema import _row, update_row_digest
    from history_engine.binance_archive import _positive_decimal, _uint

    h = sha256()
    bars = []
    with _local(path).open('rb') as stream:
        for i in range(YEAR):
            line = stream.readline(1025)
            fields = line.rstrip(b'\r\n').split(b',')
            require(0 < len(line) <= 1024 and len(fields) == (12 if peer else 7),
                    'truncated or invalid year CSV')
            start = START + STEP * i
            end = start + STEP
            if peer:
                h.update(line)
                require(_uint(fields[0]) == start and _uint(fields[6]) + 1 == end,
                        'unexpected peer timestamp')
                values = [_positive_decimal(v, permit_zero=j == 5)
                          for j, v in enumerate(fields[1:6], 1)]
            else:
                require(_uint(fields[0]) == start and _uint(fields[1]) == end,
                        'unexpected chart timestamp')
                values = [x.decode('ascii') for x in fields[2:]]
            row = _row((start, end, *values), STEP)
            if not peer:
                update_row_digest(h, row)
            bars.append(Bar(start, end, *map(float, values)))
        require(not stream.read(1) and h.hexdigest() == expected_sha, 'public year evidence mismatch')
    return tuple(bars)


def annual(source_path, btc_path, eth_path, profile, *, progress=lambda n: None):
    """Always verify original before opening either frozen, public development series."""
    source = original(source_path)
    chart = _read(btc_path, CHART_SHA)
    peer = _read(eth_path, PEER_SHA, peer=True)
    summary = _replay(source, chart, peer, profile, progress=progress, cutoffs=(480, 1440, 14400))
    reference = _replay(source, chart[:480], peer[:480], profile, progress=progress)
    require(reference['timeline_sha256'] == summary['prefixes'][480], 'prefix drift')
    return dict(schema='tradelab.ahv10.btc2025.m3.v1', source_sha256=PIN['source'],
                m3_rows_sha256=CHART_SHA, peer_csv_sha256=PEER_SHA,
                study='public_spot_development_no_external_warmup', prefix_check=480,
                broker_assumptions=dict(initial_capital=10000, fixed_units=1 if profile == FIXED else None,
                    equity_percent=100 if profile == EQUITY else None, margin_percent=100,
                    tick='0.01', contract='0.00001', fees_pct=0, slip_ticks=0,
                    same_node_exit_priority='bracket', margin_substep_clip='0.00001'),
                holdout_read=False, execution_allowed=False, native_equivalence=False, **summary)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('source', type=Path, help='original Pine or Stage28 capture, outside git')
    parser.add_argument('btc', type=Path, help='7-column ep40_public_year 3m export')
    parser.add_argument('eth', type=Path, help='12-column ETHUSDT 3m public REST CSV')
    parser.add_argument('--profile', choices=(FIXED, EQUITY), default=FIXED)
    args = parser.parse_args()
    try:
        report = annual(args.source, args.btc, args.eth, args.profile,
                        progress=lambda n: print('processed', n, file=sys.stderr, flush=True))
    except Exception as err:
        print('study stopped before acceptance:', type(err).__name__, file=sys.stderr)
        return 1
    print(json.dumps(report, default=str, sort_keys=True, allow_nan=False))
    return 0


if __name__ == '__main__':
    sys.exit(main())
