"""Offline counterfactual tests only. No performance figures or trade tape."""
from argparse import ArgumentParser
from dataclasses import replace
import json

from ahv10_acceptance import PIN, require
from ahv10_spot_year import (
    CHART_SHA, PEER_SHA, EQUITY, FIXED, _read, _replay, original,
)


def _shock(rows, index):
    """Mutate one unseen bar without changing the UTC grid or overwriting the data."""
    future = rows[index]
    changed = replace(future, high=2 * future.high, close=2 * future.high)
    return (*rows[:index], changed, *rows[index + 1:])


def _check(source, btc, eth, profile, cutoff):
    """Require both prefix invariance and evidence that the control had an effect."""
    def digest(chart, peer):
        result = _replay(source, chart, peer, profile, progress=lambda n: None,
                         cutoffs=(cutoff, cutoff + 1))
        return result['prefixes']
    baseline = digest(btc, eth)
    for chart, peer in ((_shock(btc, cutoff), eth), (btc, _shock(eth, cutoff))):
        counterfactual = digest(chart, peer)
        require(counterfactual[cutoff] == baseline[cutoff], 'future bar changed a previous close')
        require(counterfactual[cutoff + 1] != baseline[cutoff + 1],
                'negative control did not reach the request log')
    return dict(first_open_ms=btc[0].time, changed_open_ms=btc[cutoff].time,
                confirmed_bars=cutoff, prefix_sha256=baseline[cutoff],
                profile=profile, independent_perturbations=2)


def check(source_path, btc_path, eth_path, *, profile=None):
    require(profile in (None, FIXED, EQUITY), 'unsupported control profile')
    chosen = (profile,) if profile else (FIXED, EQUITY)
    source = original(source_path)
    btc = _read(btc_path, CHART_SHA)
    eth = _read(eth_path, PEER_SHA, peer=True)
    # Each 12h segment is a fresh study. Neither coincides with the December
    # fixture. Alter one candle inside a forming hour and the first of a new one.
    windows = ((14 * 480, 189), (195 * 480, 200))
    checks = [_check(source, btc[i:i+240], eth[i:i+240], setting, n)
              for i, n in windows for setting in chosen]
    return {'scope': 'counterfactual_controls_only', 'source_sha256': PIN['source'],
            'holdout_read': False, 'checks': checks}


if __name__ == '__main__':
    parser = ArgumentParser(description=__doc__)
    parser.add_argument('source')
    parser.add_argument('btc')
    parser.add_argument('eth')
    parser.add_argument('--profile', choices=(FIXED, EQUITY))
    args = parser.parse_args()
    print(json.dumps(check(args.source, args.btc, args.eth, profile=args.profile), sort_keys=True))
