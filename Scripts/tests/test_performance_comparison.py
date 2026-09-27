import importlib.util
import json
import tempfile
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location('comparison', Path(__file__).parents[1] / 'compare_shotguide_performance.py')
module = importlib.util.module_from_spec(spec)
spec.loader.exec_module(module)

class ComparisonTests(unittest.TestCase):
    def write_launch_only_bundle(self, root, scale=1, thermal='0'):
        env = dict(device_model='iPhone12,3', os='26.7', low_power='false',
                   build_configuration='Debug', battery_state='3')
        for index in range(10):
            dest = Path(root) / f'launch-{index:02d}'
            dest.mkdir(parents=True)
            rows = [dict(metric=name, milliseconds=100 * scale, mode='video', format='1080p@30',
                         thermal=thermal, horizon='false')
                    for name in ('camera_start_to_valid_preview', 'launch_to_lut_ready')]
            (dest / 'measurements.json').write_text(json.dumps(dict(
                status='completed', scenario='launch_only', measurements=rows, environment=env)))

    def write(self, root, scale=1, status='completed', thermal='0', missing=None):
        rows = []
        for name, count in module.REQUIRED.items():
            if name == missing:
                continue
            if name in {'camera_start_to_valid_preview', 'launch_to_lut_ready'}:
                count = 1
            for index in range(count):
                row = dict(metric=name, milliseconds=100 * scale, mode='video', format='1080p@30',
                                 thermal=thermal, horizon='false', delivered_frames='1800',
                                 frame_gap_p95_ms=33 * scale, cpu_seconds=2 * scale, peak_rss_bytes=1000 * scale)
                if name in module.REQUIRED_ITERATIONS:
                    row['iteration'] = str(index)
                if name == 'mode_graph_ready':
                    row['target'] = 'video' if index % 2 == 0 else 'photo'
                    row.update(resolved_mode=row['target'], measurement_boundary='graph_ready',
                               actual_active_video_device_id='physical-wide', requested_lens_id='physical-wide',
                               fresh_preview_route='existing_sensor_sample_route')
                    rows.append(dict(metric='mode_stable_preview', milliseconds=120 * scale,
                        mode='video', format='1080p@30', thermal=thermal, horizon='false',
                        iteration=str(index), target=row['target'],
                        fresh_preview_evidence='measured_existing_route', fresh_preview_window_valid='true',
                        fresh_preview_frames_per_driver='3', fresh_preview_driver_count='1',
                        fresh_preview_first_frame_ms='40', fresh_preview_stable_window_start_ms='60',
                        fresh_preview_stable_window_ms='120', fresh_preview_max_pts_gap_seconds='0.033'))
                if name == 'lens_graph_ready':
                    row['lens'] = 'wide' if index % 2 == 0 else 'telephoto'
                    row.update(measurement_boundary='graph_ready', requested_lens_id=f'physical-{row["lens"]}',
                               actual_active_video_device_id=f'physical-{row["lens"]}',
                               fresh_preview_route='existing_sensor_sample_route')
                    rows.append(dict(metric='lens_stable_preview', milliseconds=120 * scale,
                        mode='video', format='1080p@30', thermal=thermal, horizon='false',
                        iteration=str(index), requested_lens_id=row['requested_lens_id'],
                        fresh_preview_evidence='measured_existing_route', fresh_preview_window_valid='true',
                        fresh_preview_frames_per_driver='3', fresh_preview_driver_count='1',
                        fresh_preview_first_frame_ms='40', fresh_preview_stable_window_start_ms='60',
                        fresh_preview_stable_window_ms='120', fresh_preview_max_pts_gap_seconds='0.033'))
                if name == 'preview_60s':
                    row['horizon'] = 'false' if index == 0 else 'true'
                rows.append(row)
        dest = Path(root) / 'run'
        dest.mkdir()
        (dest / 'measurements.json').write_text(json.dumps(dict(status=status, measurements=rows,
            scenario='full_camera_matrix',
            measurement_validity=dict(mode_graph_readiness_complete=True, lens_graph_readiness_complete=True,
                original_save_stage_complete=True,
                mode_lens_graph_metrics_are_stable_preview=False, fresh_preview_routes_accounted=True,
                fresh_preview_required_count=40, fresh_preview_measured_count=40, fresh_preview_complete=True),
            environment=dict(device_model='iPhone12,3', os='26.7', low_power='false', build_configuration='Debug', battery_state='3'))))
        self.write_launch_only_bundle(root, scale=scale, thermal=thermal)

    def set_mode_row_multicam(self, root, requested_lens_id, front_id='front-camera', back_id='back-camera'):
        path = Path(root) / 'run' / 'measurements.json'
        report = json.loads(path.read_text())
        row = next(r for r in report['measurements'] if r['metric'] == 'mode_graph_ready')
        row.update(
            active_input_route='multicam',
            actual_active_video_device_id=f'front={front_id},back={back_id}',
            actual_front_camera_id=front_id,
            actual_back_camera_id=back_id,
            requested_lens_id=requested_lens_id,
        )
        path.write_text(json.dumps(report))

    def test_multicam_mode_accepts_requested_lens_on_either_active_side(self):
        for requested_lens_id in ('front-camera', 'back-camera'):
            with self.subTest(requested_lens_id=requested_lens_id), tempfile.TemporaryDirectory() as root:
                self.write(root)
                self.set_mode_row_multicam(root, requested_lens_id)
                module.load(root)

    def test_multicam_mode_rejects_requested_lens_outside_active_pair(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            self.set_mode_row_multicam(root, 'inactive-camera')
            with self.assertRaisesRegex(ValueError, 'absent from active MultiCam inputs'):
                module.load(root)

    def test_multicam_mode_requires_both_active_camera_ids(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            self.set_mode_row_multicam(root, 'back-camera', front_id='unavailable')
            with self.assertRaisesRegex(ValueError, 'Missing actual MultiCam input IDs'):
                module.load(root)

    def test_zero_preview_readback_also_reports_missing_fresh_route_count(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            graph_rows = [
                row for row in report['measurements']
                if row['metric'] in {'mode_graph_ready', 'lens_graph_ready'}
            ]
            unavailable_count = 0
            for row in graph_rows:
                if ((row['metric'] == 'mode_graph_ready' and int(row['iteration']) < 18)
                        or row['metric'] == 'lens_graph_ready'):
                    row['fresh_preview_route'] = 'unavailable_no_existing_sensor_sample_route'
                    unavailable_count += 1
            preview = next(
                row for row in report['measurements']
                if row['metric'] == 'preview_60s' and row['horizon'] == 'false'
            )
            preview['delivered_frames'] = '0'
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(
                ValueError,
                f'fresh-preview evidence is also unavailable for {unavailable_count}/40 mode/lens routes',
            ):
                module.load(root)

    def test_single_camera_mode_still_requires_exact_requested_lens(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            row = next(r for r in report['measurements'] if r['metric'] == 'mode_graph_ready')
            row['requested_lens_id'] = 'physical-telephoto'
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'used fallback lens'):
                module.load(root)

    def test_improvement_and_regression_are_measured(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            self.write(a)
            self.write(b, scale=.75)
            result = module.compare(a, b)
            self.assertTrue(result['improvements'])
            self.assertFalse(result['regressions'])
            self.assertTrue(module.compare(b, a)['regressions'])

    def test_missing_samples_and_failed_runs_are_not_passes(self):
        for kwargs in [dict(missing='photo_to_library'), dict(missing='record_stop_to_originals_saved'), dict(status='failed')]:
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

    def test_duplicate_iteration_is_rejected_even_when_row_total_matches(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            rows = [r for r in report['measurements'] if r['metric'] == 'mode_graph_ready']
            rows[1]['iteration'] = rows[0]['iteration']
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'Duplicate mode_graph_ready iteration'):
                module.load(root)

    def test_missing_fresh_window_for_active_route_is_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            row = next(r for r in report['measurements'] if r['metric'] == 'mode_graph_ready')
            row['fresh_preview_route'] = 'unavailable_no_existing_sensor_sample_route'
            report['measurement_validity']['fresh_preview_required_count'] = 0
            report['measurement_validity']['fresh_preview_complete'] = False
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'Measurement validity is incomplete'):
                module.load(root)

    def test_full_comparison_rejects_unavailable_fresh_route_even_when_counts_claim_complete(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            row = next(r for r in report['measurements'] if r['metric'] == 'lens_graph_ready')
            row['fresh_preview_route'] = 'unavailable_no_existing_sensor_sample_route'
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'fresh preview evidence for every mode/lens row'):
                module.load(root)

    def test_invalid_three_frame_window_is_rejected(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            report['measurements'].append(dict(
                metric='mode_stable_preview', milliseconds='100', mode='video', format='1080p@30',
                thermal='0', horizon='false', iteration='0', target='video',
                fresh_preview_evidence='measured_existing_route', fresh_preview_window_valid='false',
                fresh_preview_frames_per_driver='2', fresh_preview_driver_count='1',
                fresh_preview_first_frame_ms='40', fresh_preview_stable_window_start_ms='50',
                fresh_preview_stable_window_ms='100',
                fresh_preview_max_pts_gap_seconds='0.033'))
            graph = next(r for r in report['measurements'] if r['metric'] == 'mode_graph_ready')
            graph['fresh_preview_route'] = 'existing_sensor_sample_route'
            report['measurement_validity'].update(
                fresh_preview_required_count=40, fresh_preview_measured_count=40, fresh_preview_complete=True)
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'Invalid three-frame'):
                module.load(root)

    def test_both_preview_horizon_scenarios_are_required(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            path = Path(root) / 'run' / 'measurements.json'
            report = json.loads(path.read_text())
            previews = [r for r in report['measurements'] if r['metric'] == 'preview_60s']
            previews[1]['horizon'] = 'false'
            path.write_text(json.dumps(report))
            with self.assertRaisesRegex(ValueError, 'general and horizon-locked preview scenarios'):
                module.load(root)

    def test_launch_only_requires_ten_samples_and_explicit_scope(self):
        with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
            for root, scale in [(a, 1), (b, .75)]:
                self.write_launch_only_bundle(root, scale=scale)
            self.assertTrue(module.compare(a, b, launch_only=True)['improvements'])
            with self.assertRaises(ValueError):
                module.compare(a, b)

    def test_full_bundle_requires_ten_launch_reports_and_one_full_report(self):
        with tempfile.TemporaryDirectory() as root:
            self.write(root)
            self.assertEqual(len(list(Path(root).glob('*/measurements.json'))), 11)
            Path(root, 'launch-09', 'measurements.json').unlink()
            with self.assertRaisesRegex(ValueError, 'requires 10 launch_only reports'):
                module.load(root)

if __name__ == '__main__':
    unittest.main()
