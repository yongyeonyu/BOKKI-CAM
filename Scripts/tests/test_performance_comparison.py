import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('comparison', Path(__file__).parents[1] / 'compare_shotguide_performance.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class ComparisonTests(unittest.TestCase):
    def write(self, root, scale=1, status='completed', thermal='0', missing=None):
        rows = []
        for name, count in module.REQUIRED.items():
            if name == missing:
                continue
            for _ in range(count):
                rows.append(dict(metric=name, milliseconds=100 * scale, mode='video', format='1080p@30',
                                 thermal=thermal, horizon='false', delivered_frames='1800',
                                 frame_gap_p95_ms=33 * scale, cpu_seconds=2 * scale, peak_rss_bytes=1000 * scale))
        dest = Path(root) / 'run'
        dest.mkdir()
        (dest / 'measurements.json').write_text(json.dumps(dict(status=status, measurements=rows,
            environment=dict(device_model='iPhone12,3', os='26.7', low_power='false', build_configuration='Debug', battery_state='3'))))

    def test_improvement_and_regression_are_measured(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            self.write(a)
            self.write(b, scale=.75)
            result = module.compare(a, b)
            self.assertTrue(result['improvements'])
            self.assertFalse(result['regressions'])
            self.assertTrue(module.compare(b, a)['regressions'])

    def test_missing_samples_and_failed_runs_are_not_passes(self):
        for kwargs in [dict(missing='photo_to_library'), dict(status='failed')]:
            with tempfile.TemporaryDirectory() as a:
                self.write(a, **kwargs)
                with self.assertRaises(ValueError):
                    module.load(a)

    def test_thermal_mismatch_requires_repeat(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            self.write(a)
            self.write(b, thermal='2')
            with self.assertRaises(ValueError):
                module.compare(a, b)

    def test_launch_only_requires_ten_samples_and_explicit_scope(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            for root, scale in [(a, 1), (b, .75)]:
                self.write(root, scale=scale)
                path = Path(root) / 'run' / 'measurements.json'
                report = json.loads(path.read_text())
                report['measurements'] = [r for r in report['measurements']
                    if r['metric'] in {'camera_start_to_native_preview', 'launch_to_lut_ready'}]
                for name in {'camera_start_to_native_preview', 'launch_to_lut_ready'}:
                    report['measurements'].remove(next(r for r in report['measurements'] if r['metric'] == name))
                path.write_text(json.dumps(report))
            self.assertTrue(module.compare(a, b, launch_only=True)['improvements'])
            with self.assertRaises(ValueError):
                module.compare(a, b)

if __name__ == '__main__':
    unittest.main()
