"""Compare reordered named calls with the existing V2 price-only reference.

Uses the same column map, tolerance and closed prefix as chart_viewport_test.
This verifies arithmetic only. No trading outcomes or protected samples.
"""
import csv
from datetime import datetime
from hashlib import sha256
from io import StringIO
import json
from pathlib import Path
from pine_runtime import PineRuntime, Bar

FILE = Path(__file__).resolve().parents[1] / (
    'flutter_app/test/fixtures/tradingview/pine-logs-TradeLab Reference Logs V2.csv')
DIGEST = '6a052a535dc4bf77d3687a10446e9572bdf523a3bc80e2fe728a2c290899da7f'
NAMES = ('macd', 'signal', 'histogram', 'positive_di', 'negative_di', 'adx', 'supertrend', 'direction')
CODE = '''
indicator("Named V2 comparison")
[a,b,c]=ta.macd(siglen=9,slowlen=26,source=close,fastlen=12)
[d,e,f]=ta.dmi(adxSmoothing=14,diLength=14)
[g,h]=ta.supertrend(atrPeriod=10,factor=3.0)
plot(a)
plot(b)
plot(c)
plot(d)
plot(e)
plot(f)
plot(g)
plot(h)
'''


def compare(version):
    if version not in (5, 6):
        raise ValueError('Invalid Pine version')
    raw = FILE.read_bytes()
    if sha256(raw).hexdigest() != DIGEST:
        raise ValueError('Reference changed')
    lines = list(csv.reader(StringIO(raw.decode('utf-8'))))
    if lines[0] != ['Date', 'Message'] or len(lines) != 5336:
        raise ValueError('Unexpected price export')
    engine = PineRuntime(f'//@version={version}' + CODE)
    stats = {name: dict(numeric=0, both_missing=0, different=0, max_error=0, first_difference=None)
             for name in NAMES}
    previous = 0
    for i, (date, row) in enumerate(lines[1:-1]):
        asset, stamp, *values = row.split(',')
        stamp = int(stamp)
        if (asset != 'TVC:GOLD' or len(values) != 24 or stamp <= previous or
                stamp != int(datetime.fromisoformat(date).timestamp() * 1000)):
            raise ValueError('Mismatch in price history')
        previous = stamp
        cells = [float(x) if x != 'NaN' else None for x in values]
        out = engine.step(Bar(stamp, stamp+3600000, *cells[:5])).plots
        if len(out) != len(NAMES):
            raise ValueError('Output count changed')
        for name, expected, (_, actual) in zip(NAMES, cells[5:13], out):
            if i < 9 and name in ('supertrend', 'direction'):
                continue  # first-price sentinel and undefined trend during ATR warm-up
            entry = stats[name]
            if expected is None and actual is None:
                entry['both_missing'] += 1
                continue
            if expected is not None and actual is not None:
                entry['numeric'] += 1
                err = abs(expected-actual)
                entry['max_error'] = max(entry['max_error'], err)
                if err <= (0 if name == 'direction' else 1e-6):
                    continue
            entry['different'] += 1
            if entry['first_difference'] is None:
                entry['first_difference'] = dict(index=i, time=stamp, expected=expected, actual=actual)
    return dict(sha256=DIGEST, version=version, bars=5334, rows=stats)


SCALAR_FILE = FILE.with_name('4_5778588908598075071.csv')
SCALAR_DIGEST = '64b557c209f44c387a127bdf213703d4858fa3d62305711a12630713422221b3'
SCALAR_CODE = '''
indicator("Existing scalar reference")
plot(ta.ema(length=14,source=close))
plot(ta.rsi(length=14,source=close))
plot(ta.atr(length=14))
'''


def compare_scalars(version):
    # Use the window and the three labelled fields already established by
    # chart_viewport_test.dart. Columns without an identity stay unscored.
    if version not in (5, 6):
        raise ValueError('Invalid Pine version')
    raw = SCALAR_FILE.read_bytes()
    if sha256(raw).hexdigest() != SCALAR_DIGEST:
        raise ValueError('Scalar reference changed')
    lines = list(csv.reader(StringIO(raw.decode('utf-8'))))
    if len(lines) != 1000 or lines[0] != ['Date', 'Message']:
        raise ValueError('Unexpected scalar history')
    engine = PineRuntime(f'//@version={version}' + SCALAR_CODE)
    stats = {k: dict(warmup_differences=0, compared=0, different=0,
                     max_error=0, first_difference=None) for k in ('ema', 'rsi', 'atr')}
    previous = 0
    for i, (date, row) in enumerate(lines[1:-1]):
        asset, interval, t, *values = row.split(',')
        stamp = int(t)
        if (asset != 'TVC:GOLD' or interval != '60' or len(values) != 9 or stamp <= previous
                or int(datetime.fromisoformat(date).timestamp() * 1000) != stamp):
            raise ValueError('Unexpected scalar export row')
        previous = stamp
        fields = list(map(float, values))
        results = engine.step(Bar(stamp, stamp + 3600000, *fields[:5])).plots
        if len(results) != 3:
            raise ValueError('Incomplete scalar result')
        for key, expected, (_, actual) in zip(stats, fields[5:8], results):
            stat = stats[key]
            error = abs(actual - expected) if actual is not None else None
            matched = error is not None and error <= 1e-6
            if i < 300:
                stat['warmup_differences'] += int(not matched)
                continue
            stat['compared'] += 1
            if error is not None:
                stat['max_error'] = max(error, stat['max_error'])
            if not matched:
                stat['different'] += 1
                if stat['first_difference'] is None:
                    stat['first_difference'] = dict(index=i, time=stamp,
                                                    actual=actual, expected=expected)
    return dict(sha256=SCALAR_DIGEST, version=version, bars=998, warmup=300, rows=stats)


if __name__ == '__main__':
    print(json.dumps([check(v) for check in (compare, compare_scalars)
                      for v in (5, 6)], indent=2, allow_nan=False))
