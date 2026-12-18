"""Compare engine timings for identical approved Android chart workloads.

Input: two JSON envelopes, each with the same public device_profile metadata
and chart_engine_timings from the Android integration test. Device metadata is
operator supplied; this tool does not authenticate it or certify display FPS,
touch latency, GPU utilization or TradingView parity. No device serials.
"""
import argparse
import json
import math
from pathlib import Path

_SCENARIOS = {'pan', 'pinch', 'multi_pane_pan', 'multi_pane_pinch',
              'crosshair_tracking', 'study_resize'}
_METRICS = tuple(f'{stage}_p{percentile}_us'
                 for stage in ('build', 'raster', 'flutter_total')
                 for percentile in (50, 95, 99))
_DEVICE = {'model', 'android_api', 'abi', 'refresh_hz', 'power_profile',
           'thermal_band'}
_CAP = 1_000_000


def _number(value, minimum=0):
    return (type(value) in (int, float) and math.isfinite(value)
            and value >= minimum)


def _device(data):
    profile = data.get('device_profile')
    if type(profile) is not dict or set(profile) != _DEVICE:
        raise ValueError('exact public device profile required (no serial)')
    if (profile['android_api'] != 33 or profile['abi'] != 'arm64-v8a'
            or not _number(profile['refresh_hz'], 1)
            or any(type(profile[k]) is not str or not profile[k].strip()
                   for k in ('model', 'thermal_band', 'power_profile'))):
        raise ValueError('Android 13 ARM64 device profile required')
    return profile


def compare(before, after):
    if type(before) is not dict or type(after) is not dict:
        raise ValueError('expected two chart profile envelopes')
    if _device(before) != _device(after):
        raise ValueError('device, display, power or thermal mismatch')
    a, b = (v.get('chart_engine_timings') for v in (before, after))
    if any(type(v) is not dict or set(v) != _SCENARIOS for v in (a, b)):
        raise ValueError('six matching chart scenarios required')
    results = {}
    for scenario in sorted(_SCENARIOS):
        lhs, rhs = a[scenario], b[scenario]
        for point in (lhs, rhs):
            if type(point) is not dict:
                raise ValueError(f'{scenario}: invalid timing record')
            work, gesture = point.get('workload'), point.get('gesture')
            if (type(work) is not dict or type(gesture) is not dict
                    or work.get('fixture') != 'synthetic_offline'
                    or work.get('workload_version') != 'chart-gesture-v2'
                    or work.get('profile_build') is not True
                    or work.get('rows') != 500
                    or type(work.get('fixture_sha256')) is not str
                    or len(work['fixture_sha256']) != 64
                    or any(c not in '0123456789abcdef' for c in work['fixture_sha256'])
                    or not all(_number(work.get(k), 1) for k in
                               ('logical_chart_width', 'logical_chart_height',
                                'device_pixel_ratio'))
                    or gesture.get('script_version') != 'trade-chart-gestures-1'
                    or gesture.get('steps') != 240 or gesture.get('requested_tick_ms') != 16
                    or not all(_number(gesture.get(k), 1) for k in ('target_width', 'target_height'))
                    or not all(_number(gesture.get(k)) for k in ('target_left', 'target_top'))
                    or point.get('measurement_scope') != 'Flutter engine scheduling, not visible frames'
                    or type(point.get('sample_count')) is not int
                    or not 120 <= point['sample_count'] <= 10_000
                    or any(type(point.get(m)) is not int or point[m] < 0 for m in _METRICS)):
                raise ValueError(f'{scenario}: invalid or incomplete timing record')
            for stage in ('build', 'raster', 'flutter_total'):
                values = [point[f'{stage}_p{p}_us'] for p in (50, 95, 99)]
                if values != sorted(values):
                    raise ValueError(f'{scenario}: unordered percentiles')
        if lhs['workload'] != rhs['workload'] or lhs['gesture'] != rhs['gesture']:
            raise ValueError(f'{scenario}: fixture, viewport or gesture mismatch')
        results[scenario] = {
            'samples': [lhs['sample_count'], rhs['sample_count']],
            'delta_us_after_minus_before': {m: rhs[m] - lhs[m] for m in _METRICS},
        }
    return {'scope': 'reported_flutter_engine_timings_only',
            'device_metadata_operator_supplied': True,
            'scenarios': results}


def _read(path):
    with Path(path).open('rb') as handle:
        raw = handle.read(_CAP + 1)
    if len(raw) > _CAP:
        raise ValueError('timing input exceeds 1 MB')
    return json.loads(raw)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('before')
    parser.add_argument('after')
    args = parser.parse_args()
    try:
        out = compare(_read(args.before), _read(args.after))
    except (ValueError, OSError, OverflowError) as exc:
        parser.exit(2, f'comparison refused: {exc}\n')
    print(json.dumps(out, sort_keys=True))


if __name__ == '__main__':
    main()
