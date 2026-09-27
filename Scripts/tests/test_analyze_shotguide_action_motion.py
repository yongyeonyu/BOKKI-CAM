import importlib.util
import json
import math
import sys
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

import cv2
import numpy as np

spec = importlib.util.spec_from_file_location(
    "action_motion", Path(__file__).parents[1] / "analyze_shotguide_action_motion.py"
)
module = importlib.util.module_from_spec(spec)
sys.modules[spec.name] = module
spec.loader.exec_module(module)


def synthetic_texture(width=320, height=240):
    rng = np.random.default_rng(2701)
    image = rng.integers(0, 256, (height, width), dtype=np.uint8)
    image = cv2.GaussianBlur(image, (3, 3), 0.5)
    for index in range(80):
        x = int(rng.integers(10, width - 10))
        y = int(rng.integers(10, height - 10))
        cv2.circle(image, (x, y), int(rng.integers(2, 9)), int(rng.integers(0, 256)), -1)
    return image


class ActionMotionAnalysisTests(unittest.TestCase):
    def test_ransac_affine_recovers_relative_crop_scale(self):
        source = synthetic_texture()
        height, width = source.shape
        scale = 1.14
        matrix = np.array([
            [scale, 0, (1 - scale) * width / 2 + 7],
            [0, scale, (1 - scale) * height / 2 - 4],
        ], dtype=np.float32)
        target = cv2.warpAffine(source, matrix, (width, height), borderMode=cv2.BORDER_REFLECT)
        fit = module._fit_affine(source, target)
        self.assertAlmostEqual(fit["scale"], scale, delta=0.025)
        self.assertGreaterEqual(fit["inlier_ratio"], module.MIN_INLIER_RATIO)
        self.assertLessEqual(fit["rmse_px"], module.MAX_AFFINE_RMSE_PX)

    def test_relative_scale_uses_six_distinct_static_baseline_times_and_rejects_missing(self):
        high = synthetic_texture()
        height, width = high.shape
        scale = 1.12
        matrix = np.array([
            [scale, 0, (1 - scale) * width / 2],
            [0, scale, (1 - scale) * height / 2],
        ], dtype=np.float32)
        action = cv2.warpAffine(high, matrix, (width, height), borderMode=cv2.BORDER_REFLECT)
        high_baselines = {
            target: (target + 0.01, high.copy()) for target in module.BASELINE_TIMES
        }
        action_baselines = {
            target: (target + 0.02, action.copy()) for target in module.BASELINE_TIMES
        }
        high_run = SimpleNamespace(arm="high1", video={"baseline_frames": high_baselines})
        action_run = SimpleNamespace(arm="action1", video={"baseline_frames": action_baselines})
        result = module._estimate_relative_output_scale(high_run, action_run)
        fits = result["scale_fits"]
        self.assertEqual([fit["target_time_s"] for fit in fits], list(module.BASELINE_TIMES))
        self.assertEqual(len({fit["high_time_s"] for fit in fits}), 6)
        self.assertEqual(len({fit["action_time_s"] for fit in fits}), 6)
        self.assertTrue(all(fit["high_time_s"] < module.WINDOW_START for fit in fits))
        self.assertTrue(all(fit["action_time_s"] < module.WINDOW_START for fit in fits))
        del action_baselines[5.0]
        with self.assertRaisesRegex(module.InvalidComparison, "all six static baseline times"):
            module._estimate_relative_output_scale(high_run, action_run)

    def test_30hz_band_estimator_resolves_six_hz_shake_without_five_hz_alias(self):
        times_30 = np.arange(0.0, 30.0, 1.0 / 30.0)
        high = 4.0 * np.sin(2.0 * math.pi * 6.0 * times_30)
        action = 2.0 * np.sin(2.0 * math.pi * 6.0 * times_30)
        high_band = module._band_stats(times_30, high, 30.0, 1.0, 12.0)
        action_band = module._band_stats(times_30, action, 30.0, 1.0, 12.0)
        self.assertAlmostEqual(high_band["dominant_frequency_hz"], 6.0, delta=0.05)
        self.assertAlmostEqual(action_band["dominant_frequency_hz"], 6.0, delta=0.05)
        self.assertAlmostEqual(high_band["rms"], 4.0 / math.sqrt(2.0), delta=0.02)
        self.assertAlmostEqual(action_band["rms"] / high_band["rms"], 0.5, delta=0.02)
        angle_band = module._band_stats(
            times_30, high, 30.0, 1.0, 12.0, integrate_rate=True
        )
        self.assertAlmostEqual(
            angle_band["rms"], 4.0 / (2.0 * math.pi * 6.0 * math.sqrt(2.0)), delta=0.002
        )

        # A 5Hz cadence aliases the same known 6Hz shake to 1Hz.
        times_5 = np.arange(0.0, 30.0, 1.0 / 5.0)
        aliased = module._band_stats(
            times_5, 4.0 * np.sin(2.0 * math.pi * 6.0 * times_5), 5.0, 0.5, 2.0
        )
        self.assertAlmostEqual(aliased["dominant_frequency_hz"], 1.0, delta=0.05)

    def test_low_texture_fails_closed(self):
        blank = np.zeros((360, 480), dtype=np.uint8)
        with self.assertRaisesRegex(module.InvalidComparison, "Insufficient ORB texture"):
            module._fit_affine(blank, blank)

    def test_unknown_effective_crop_fov_is_not_treated_as_numeric_evidence(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            (directory / "motion-samples.json").write_text("[]")
            report = {
                "request_id": "ACTION2701-MATCHED",
                "arm": "action1",
                "status": "completed",
                "measurements": [
                    {"metric": "matched_recording_start"},
                    {"metric": "matched_motion_window", "effective_action_crop_fov_readback": "pending"},
                    {"metric": "matched_recording_end"},
                ],
            }
            (directory / "measurements.json").write_text(json.dumps(report))
            with self.assertRaisesRegex(module.InvalidComparison, "must remain explicitly unavailable"):
                module._load_run(directory, "action1")

    def test_ultrawide_device_type_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            directory = Path(temporary)
            (directory / "motion-samples.json").write_text("[]")
            rows = [
                {"metric": "matched_recording_start", "choice": "action",
                 "movie_recording": "true", "movie_supported": "true",
                 "movie_preferred": "5", "movie_active": "5",
                 "requested_active_mode": "5", "device_lens": "AVCaptureDeviceTypeBuiltInUltraWideCamera"},
                {"metric": "matched_motion_window",
                 "effective_action_crop_fov_readback": "unavailable_from_AVFoundation"},
                {"metric": "matched_recording_end"},
                {"metric": "saved_asset", "source": "PhotoKit_original_resource"},
            ]
            (directory / "measurements.json").write_text(json.dumps({
                "request_id": "ACTION2701-MATCHED", "arm": "action1",
                "status": "completed", "measurements": rows,
            }))
            with self.assertRaisesRegex(module.InvalidComparison, "physical built-in wide-angle"):
                module._load_run(directory, "action1")

    def test_quality_degradation_over_ten_percent_requires_review(self):
        high_video = {"estimated_missing_frames": 0, "decoded_frames_in_10_40s": 3600}
        action_video = {"estimated_missing_frames": 40, "decoded_frames_in_10_40s": 3600}
        high_image = {
            "p95_affine_rmse_px": 2.0,
            "blur_laplacian_variance_median": 100.0,
            "median_inlier_ratio": 0.8,
        }
        action_image = {
            "p95_affine_rmse_px": 2.3,
            "blur_laplacian_variance_median": 88.0,
            "median_inlier_ratio": 0.70,
        }
        changes, reasons = module._quality_review(
            high_video, action_video, high_image, action_image
        )
        self.assertEqual(len(reasons), 4)
        self.assertGreater(changes["affine_p95_rmse_degradation_percent"], 10)
        self.assertGreater(changes["blur_laplacian_degradation_percent"], 10)

    def _write_matched_bundle(self, root):
        base = synthetic_texture()
        fps = 30
        duration = 61
        for arm_index, arm in enumerate(module.ARMS):
            run_id = f"synthetic-{arm_index}"
            directory = root / f"{arm}-{run_id}"
            directory.mkdir()
            is_action = arm.startswith("action")
            zoom = 1.12 if is_action else 1.0
            motion_scale = 0.43 if is_action else 1.0
            path = directory / "photo-original.mp4"
            writer = cv2.VideoWriter(
                str(path), cv2.VideoWriter_fourcc(*"mp4v"), fps,
                (base.shape[1], base.shape[0]), isColor=False
            )
            self.assertTrue(writer.isOpened(), "OpenCV mp4v writer is required for this synthetic test")
            for frame_index in range(duration * fps):
                t = frame_index / fps
                # Stay still for the first ten seconds for the scale fit. The
                # same deterministic scene/motion input is used for all arms.
                shift_x = motion_scale * (
                    8.0 * math.sin(2.0 * math.pi * t / 3.0)
                    + 2.0 * math.sin(2.0 * math.pi * 6.0 * t)
                ) if 10 <= t <= 40 else 0.0
                shift_y = motion_scale * (
                    5.0 * math.sin(2.0 * math.pi * t / 4.0)
                    + 1.5 * math.sin(2.0 * math.pi * 6.0 * t + 0.5)
                ) if 10 <= t <= 40 else 0.0
                h, w = base.shape
                matrix = np.array([
                    [zoom, 0, (1 - zoom) * w / 2 + shift_x],
                    [0, zoom, (1 - zoom) * h / 2 + shift_y],
                ], dtype=np.float32)
                frame = cv2.warpAffine(
                    base, matrix, (w, h), borderMode=cv2.BORDER_REFLECT
                )
                writer.write(frame)
            writer.release()

            samples = []
            for sample_index in range(duration * 100):
                rel = sample_index / 100.0
                gyro = (
                    0.20 + 0.05 * math.sin(2.0 * math.pi * rel / 3.0)
                    + 0.04 * math.sin(2.0 * math.pi * 6.0 * rel)
                )
                samples.append({
                    "callbackUptime": 1000.0 + rel,
                    "coreMotionTimestamp": 900.0 + rel,
                    "rotationRate": [gyro, 0.0, 0.0],
                    "userAcceleration": [0.0, 0.0, 0.0],
                    "attitude": [0.0, 0.0, 0.0],
                })
            (directory / "motion-samples.json").write_text(json.dumps(samples))
            expected_mode = "5" if is_action else "3"
            start = {
                "metric": "matched_recording_start",
                "choice": "action" if is_action else "high",
                "movie_recording": "true",
                "movie_supported": "true",
                "movie_preferred": expected_mode,
                "movie_active": expected_mode,
                "requested_active_mode": expected_mode,
                "common_physical_lens_id": "rear-wide",
                "common_requested_width": "320",
                "common_requested_height": "240",
                "common_requested_fps": str(fps),
                "device_format": "320x240",
                "device_fps": str(fps),
                "device_lens": "AVCaptureDeviceTypeBuiltInWideAngleCamera",
                "recording_start_observed_uptime": "1000",
                "recording_start_thermal_state": "0",
            }
            motion = {
                "metric": "matched_motion_window",
                "window_start_uptime": "1010",
                "window_end_uptime": "1040",
                "sample_count": str(3_001),
                "sample_file": "motion-samples.json",
                "core_motion_to_uptime_offset_start_s": "100",
                "core_motion_to_uptime_offset_end_s": "100",
                "effective_action_crop_fov_readback": "unavailable_from_AVFoundation",
                "recording_stop_thermal_state": "0",
            }
            end = {
                "metric": "matched_recording_end",
                "recording_start_thermal_state": "0",
                "recording_stop_thermal_state": "0",
            }
            saved = {
                "metric": "saved_asset",
                "source": "PhotoKit_original_resource",
                "file": path.name,
                "fps": str(fps),
                "duration": "61",
                "pts_regressions": "0",
                "decoded_frames": str(duration * fps),
                "nonblack_frames_sampled_luma": str(duration * fps),
                "audio_samples": "100",
            }
            report = {
                "request_id": "ACTION2701-MATCHED",
                "run_id": run_id,
                "arm": arm,
                "status": "completed",
                "environment": {
                    "device_model": "synthetic-device",
                    "os": "synthetic-os",
                    "low_power": "false",
                    "thermal": "0",
                },
                "measurements": [start, motion, end, saved],
            }
            (directory / "measurements.json").write_text(json.dumps(report))

    def test_four_arm_synthetic_bundle_is_analyzed_with_relative_crop_correction(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self._write_matched_bundle(root)
            result = module.analyze(root)
            self.assertEqual(result["status"], "valid_measurements_for_review")
            self.assertEqual(len(result["analysis"]["pair_results"]), 2)
            for pair in result["analysis"]["pair_results"]:
                self.assertAlmostEqual(
                    pair["relative_output_scale_action_over_high"], 1.12, delta=0.08
                )
                action_arm = pair["pair"][1]
                baseline_fits = result["runs"][action_arm]["video"]["relative_output_scale"]["scale_fits"]
                self.assertEqual(
                    [fit["target_time_s"] for fit in baseline_fits], list(module.BASELINE_TIMES)
                )
                self.assertEqual(len({fit["high_time_s"] for fit in baseline_fits}), 6)
                self.assertTrue(all(fit["high_time_s"] < module.WINDOW_START for fit in baseline_fits))
                self.assertTrue(all(fit["action_time_s"] < module.WINDOW_START for fit in baseline_fits))
                high_arm, action_arm = pair["pair"]
                for arm in (high_arm, action_arm):
                    peak = result["runs"][arm]["image_motion"][
                        "one_to_twelve_hz_residual_translation_dominant_frequency_hz"
                    ]
                    self.assertAlmostEqual(peak, 6.0, delta=0.5)
                self.assertLess(pair["action_over_high_1_12hz_residual_ratio"], 0.80)

    def test_cross_thermal_bundle_is_invalid(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self._write_matched_bundle(root)
            report_path = root / "action2-synthetic-2" / "measurements.json"
            report = json.loads(report_path.read_text())
            for row in report["measurements"]:
                if row["metric"] in {"matched_recording_start", "matched_recording_end"}:
                    row["recording_start_thermal_state"] = "1"
                    row["recording_stop_thermal_state"] = "1"
                elif row["metric"] == "matched_motion_window":
                    row["recording_stop_thermal_state"] = "1"
            report_path.write_text(json.dumps(report))
            with self.assertRaisesRegex(module.InvalidComparison, "Thermal states differ"):
                module.analyze(root)

    def test_equal_serious_or_critical_thermal_conditions_are_invalid(self):
        for thermal_state in ("2", "3"):
            with self.subTest(thermal_state=thermal_state):
                runs = {}
                for index, arm in enumerate(module.ARMS):
                    runs[arm] = SimpleNamespace(
                        arm=arm,
                        start_row={
                            "common_requested_width": "320",
                            "common_requested_height": "240",
                            "common_requested_fps": "120",
                            "common_physical_lens_id": "rear-wide",
                            "device_format": "320x240",
                            "device_fps": "120",
                        },
                        environment={
                            "device_model": "synthetic-device",
                            "os": "synthetic-os",
                            "low_power": "false",
                            "thermal": thermal_state,
                        },
                        thermal_start=thermal_state,
                        thermal_end=thermal_state,
                        report={"run_id": f"run-{index}"},
                    )
                with self.assertRaisesRegex(module.InvalidComparison, "nominal thermal raw value 0"):
                    module._validate_matched_runs(runs)


if __name__ == "__main__":
    unittest.main()
