"""Reduce offline study receipts to a deterministic Flutter reference.

Only the allowlisted aggregate fields can leave the research host. The
embedded digest detects drift, it does not authenticate a research host.
"""
from argparse import ArgumentParser
from calendar import monthrange
from decimal import Decimal as D, localcontext
from hashlib import sha256
import json

from ahv10_acceptance import PIN, require
from ahv10_spot_year import CHART_SHA, EQUITY, FIXED, PEER_SHA, YEAR, _local
from history_engine.ep40_public_year import YEAR_PIN


def _read(path):
    path = _local(path)
    require(path.stat().st_size <= 65536, 'oversized receipt')
    return json.loads(path.read_bytes())


def _money(value):
    require(type(value) is str and len(value) <= 64, 'invalid amount')
    n = D(value)
    require(n.is_finite() and abs(n) < 10**12 and n.as_tuple().exponent >= -48,
            'amount out of range')
    return format(n, 'f')


def _count(n):
    require(type(n) is int and 0 <= n <= YEAR * 10, 'invalid count')
    return n


def _run(receipt, profile):
    if receipt is None:
        return None
    terms = receipt['broker_assumptions']
    require(receipt['schema'] == 'tradelab.ahv10.btc2025.m3.v1'
            and receipt['profile'] == profile and receipt['source_sha256'] == PIN['source']
            and receipt['study'] == 'public_spot_development_no_external_warmup'
            and receipt['m3_rows_sha256'] == CHART_SHA and receipt['peer_csv_sha256'] == PEER_SHA
            and receipt['rows'] == YEAR and receipt['prefix_check'] == 480
            and all(receipt[k] is False for k in ('holdout_read', 'execution_allowed', 'native_equivalence'))
            and terms == dict(initial_capital=10000, fixed_units=1 if profile == FIXED else None,
                              equity_percent=100 if profile == EQUITY else None,
                              margin_percent=100, tick='0.01', contract='0.00001',
                              fees_pct=0, slip_ticks=0, same_node_exit_priority='bracket',
                              margin_substep_clip='0.00001'),
            'unexpected run profile, inputs or scope')
    digest = receipt['timeline_sha256']
    require(type(digest) is str and len(digest) == 64 and bytes.fromhex(digest).hex() == digest,
            'invalid timeline digest')
    stats = receipt['realized']
    end, pnl, open_pnl = map(_money, (receipt['end_equity'], stats['net'], receipt['open_pnl']))
    require(D(end) == D(10000) + D(pnl) + D(open_pnl), 'unreconciled end equity')
    result = dict(profile=profile, timeline=digest, end=end, realized=pnl, open=open_pnl,
                  drawdown_pct=_money(receipt['max_drawdown_pct_at_close']),
                  entries=_count(receipt['requested_entries']),
                  unfilled=_count(receipt['entry_requests_without_fill']),
                  fills=_count(receipt['fills']), closed_legs=_count(stats['closes']),
                  liquidations=_count(receipt['margin_events']))
    require(result['unfilled'] <= result['entries'] and D(result['drawdown_pct']) >= 0,
            'inconsistent entry counts or drawdown')
    # In this specific pinned spot year, every low exceeds initial capital.
    # With zero initial exposure and full margin, a one-BTC entry cannot fill.
    if profile == FIXED:
        require(result['fills'] == 0, 'unexpected fixed-size fill')
    if result['fills'] == 0:
        require(result['unfilled'] == result['entries']
                and result['closed_legs'] == result['liquidations'] == 0
                and D(result['drawdown_pct']) == D(pnl) == D(open_pnl) == 0,
                'ledger changed without a fill')
    return result


def _market_summary(market):
    """Check continuity, counts and pricing of each UTC month before export."""
    require(market['bars'] == market['matches'] == YEAR and market['m3_sha256'] == CHART_SHA
            and market['scope'] == 'public_BTCUSDT_spot_market_only_no_strategy'
            and market['daily_returns'] == 365 and len(market['months']) == 12,
            'invalid market scope')
    positive = _count(market['positive_days'])
    dd = _money(market['max_drawdown_pct_m3_mark'])
    sd = _money(market['daily_sample_sd_pct'])
    low = _money(market['minimum_low'])
    first = prior = D(_money(market['first_open']))
    price = _money(market['price_return_pct'])
    require(positive <= 365 and 0 <= D(dd) <= 100 and D(sd) >= 0 and first >= D(low) > 10000,
            'invalid market benchmark')
    monthly = []
    with localcontext() as ctx:
        ctx.prec = 40
        for month in range(1, 13):
            row = market['months'].get(f'2025-{month:02d}')
            require(row and row['rows'] == 480 * monthrange(2025, month)[1]
                    and D(_money(row['start'])) == prior, 'inconsistent monthly sequence')
            end = D(_money(row['end']))
            pct = _money(row['price_return_pct'])
            require(end >= D(low) and (end / prior - 1) * 100 == D(pct),
                    'inconsistent monthly return')
            monthly.append(pct)
            prior = end
        require(D(_money(market['last_close'])) == prior and (prior / first - 1) * 100 == D(price),
                'inconsistent yearly return')
    return dict(lowest=low, price_pct=price, daily_sd_pct=sd, monthly_pct=monthly,
                positive_days=positive, market_drawdown_pct=dd)


def snapshot(market, fixed=None, sensitivity=None):
    data = dict(version=2, source=PIN['source'], m1=YEAR_PIN, m3=CHART_SHA, peer=PEER_SHA,
                minutes=YEAR * 3, bars=YEAR, **_market_summary(market),
                fixed=_run(fixed, FIXED), sensitivity=_run(sensitivity, EQUITY))
    raw = json.dumps(data, sort_keys=True, separators=(',', ':'), allow_nan=False)
    return ("// Generated by quant_lab/ahv10_spot_report.py. Public aggregates only.\n"
            f"const ep40Ahv10Sha = '{sha256(raw.encode()).hexdigest()}';\n"
            f"const ep40Ahv10Json = r'{raw}';\n")


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('market', help='complete ahv10_spot_market receipt')
    parser.add_argument('--fixed', help='complete default profile only')
    parser.add_argument('--sensitivity', help='complete equity profile only')
    args = parser.parse_args()
    print(snapshot(_read(args.market), _read(args.fixed) if args.fixed else None,
                   _read(args.sensitivity) if args.sensitivity else None), end='')
