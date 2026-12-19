import copy
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

from chart_profile_compare import _METRICS, _SCENARIOS, compare


def fixture():
    work = dict(workload_version='chart-gesture-v2', fixture='synthetic_offline',
                profile_build=True, rows=500, fixture_sha256='9' * 64,
                logical_chart_width=390, logical_chart_height=500,
                device_pixel_ratio=2.5)
    gesture = dict(script_version='trade-chart-gestures-1', steps=240,
                   requested_tick_ms=16, target_width=390, target_height=500,
                   target_left=0, target_top=20)
    return dict(device_profile=dict(model='Example', android_api=33, abi='arm64-v8a',
                                    refresh_hz=60, power_profile='standard', thermal_band='nominal'),
                chart_engine_timings={s: dict(workload=copy.deepcopy(work), gesture=copy.deepcopy(gesture),
                    measurement_scope='Flutter engine scheduling, not visible frames',
                    sample_count=200, **{m: 1000 for m in _METRICS}) for s in _SCENARIOS})


class ChartProfileCompareTest(unittest.TestCase):
    def test_cli_reports_signed_deltas_and_sample_counts(self):
        a, b = fixture(), fixture()
        b['chart_engine_timings']['pan'].update(raster_p50_us=950, raster_p99_us=1100, sample_count=245)
        with tempfile.TemporaryDirectory() as directory:
            files = [Path(directory) / f'{i}.json' for i in range(2)]
            for path, value in zip(files, (a, b)):
                path.write_text(json.dumps(value))
            out = subprocess.check_output([sys.executable,
                str(Path(__file__).with_name('chart_profile_compare.py')), *files], timeout=5)
        result = json.loads(out)
        self.assertEqual(result['scope'], 'reported_flutter_engine_timings_only')
        self.assertTrue(result['device_metadata_operator_supplied'])
        pan = result['scenarios']['pan']
        self.assertEqual(pan['samples'], [200, 245])
        self.assertEqual(pan['delta_us_after_minus_before']['raster_p50_us'], -50)
        self.assertEqual(pan['delta_us_after_minus_before']['raster_p99_us'], 100)

    def test_rejects_incomparable_or_invalid_samples(self):
        mutations = [
            ('device', lambda x: x['device_profile'].update(thermal_band='hot')),
            ('device field', lambda x: x['device_profile'].update(serial='not permitted')),
            ('pinch rectangle', lambda x: x['chart_engine_timings']['pinch']['gesture'].update(target_width=400)),
            ('fixture', lambda x: x['chart_engine_timings']['pan']['workload'].update(fixture_sha256='8' * 64)),
            ('not Android', lambda x: x['device_profile'].update(android_api=30)),
            ('debug', lambda x: x['chart_engine_timings']['pan']['workload'].update(profile_build=False)),
            ('sampling', lambda x: x['chart_engine_timings']['pan'].update(sample_count=119)),
            ('ordering', lambda x: x['chart_engine_timings']['pan'].update(raster_p95_us=2000)),
            ('scope', lambda x: x['chart_engine_timings']['pan'].update(measurement_scope='display FPS')),
            ('scenario', lambda x: x['chart_engine_timings'].pop('pan')),
        ]
        for name, mutate in mutations:
            with self.subTest(name=name):
                b = fixture()
                mutate(b)
                with self.assertRaises(ValueError):
                    compare(fixture(), b)
