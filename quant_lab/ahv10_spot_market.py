"""Validate public BTCUSDT 3m against the independently captured 1m aggregation.

The reference and published REST observations share their venue. This checks
two ingestion paths, never independently establishes the exchange truth.
"""
import argparse
from datetime import datetime, timezone
from decimal import Decimal as D, localcontext
from hashlib import sha256
import json
from statistics import stdev

from ahv10_spot_year import CHART_SHA, START, STEP, YEAR, _local
from history_engine.binance_archive import _positive_decimal, _uint
from history_engine.schema import _row, update_row_digest


def _market_line(stream, when, *, direct):
    raw = stream.readline(1025)
    fields = raw.rstrip(b'\r\n').split(b',')
    if len(raw) > 1024 or len(fields) != (12 if direct else 7):
        raise ValueError('missing or oversized public 3m record')
    if _uint(fields[0]) != when or _uint(fields[6 if direct else 1]) != when + STEP - int(direct):
        raise ValueError('misaligned 3m timestamp')
    if direct:
        values = [_positive_decimal(v, permit_zero=i == 5)
                  for i, v in enumerate(fields[1:6], 1)]
    else:
        values = [v.decode('ascii') for v in fields[2:]]
    return _row((when, when + STEP, *values), STEP)


def _rows(aggregated, published):
    local, remote = sha256(), sha256()
    for i in range(YEAR):
        when = START + i * STEP
        a = _market_line(aggregated, when, direct=False)
        b = _market_line(published, when, direct=True)
        if a != b:
            raise ValueError(f'first BTCUSDT 3m mismatch at open_ms={when}')
        update_row_digest(local, a)
        update_row_digest(remote, b)
        yield a
    if aggregated.read(1) or published.read(1):
        raise ValueError('extra bar after UTC year')
    if local.hexdigest() != CHART_SHA or remote.hexdigest() != CHART_SHA:
        raise ValueError('unapproved BTCUSDT 3m year')


def compare(aggregated, published):
    """Publish a summary only after all counts, row values and pins match."""
    if _local(aggregated).samefile(_local(published)):
        raise ValueError('expected two independent captures')
    with open(aggregated, 'rb') as a, open(published, 'rb') as b, localcontext() as ctx:
        ctx.prec = 40
        periods = {}
        daily_returns = []
        peak = minimum = initial = None
        max_dd = D(0)
        for i, row in enumerate(_rows(a, b)):
            close = D(row.close)
            if initial is None:
                peak = initial = prior_day = D(row.open)
                minimum = D(row.low)
            minimum = min(minimum, D(row.low))
            peak = max(peak, close)
            max_dd = max(max_dd, 100 * (peak - close) / peak)
            if i % 480 == 0:
                month = datetime.fromtimestamp(row.open_ms // 1000, tz=timezone.utc).strftime('%Y-%m')
                if month not in periods:
                    periods[month] = dict(rows=0, start=prior_day)
            month_data = periods[month]
            month_data['rows'] += 1
            month_data['end'] = close
            if (i + 1) % 480 == 0:
                daily_returns.append(close / prior_day - 1)
                prior_day = close
        if len(periods) != 12 or len(daily_returns) != 365:
            raise ValueError('incomplete development year')
        for item in periods.values():
            item['price_return_pct'] = (item['end'] / item['start'] - 1) * 100
        return dict(scope='public_BTCUSDT_spot_market_only_no_strategy',
                    bars=YEAR, matches=YEAR, m3_sha256=CHART_SHA, first_open=initial,
                    last_close=close, minimum_low=minimum, months=periods,
                    price_return_pct=(close / initial - 1) * 100,
                    max_drawdown_pct_m3_mark=max_dd, daily_returns=len(daily_returns),
                    daily_sample_sd_pct=100 * stdev(daily_returns),
                    positive_days=sum(v > 0 for v in daily_returns))


if __name__ == '__main__':
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('aggregated', help='7-column ep40_public_year BTC 3m export')
    parser.add_argument('published', help='12-column BTCUSDT spot 3m REST CSV, no header')
    args = parser.parse_args()
    print(json.dumps(compare(args.aggregated, args.published), default=str, sort_keys=True))
