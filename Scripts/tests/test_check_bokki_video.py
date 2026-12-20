import importlib.util
import unittest
from contextlib import redirect_stdout
from copy import deepcopy
from io import StringIO
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "video", Path(__file__).parents[1] / "check_bokki_video.py")
video = importlib.util.module_from_spec(spec)
spec.loader.exec_module(video)


class VideoTests(unittest.TestCase):
    def setUp(self):
        self.data = {"streams": [{"color_transfer": "arib-std-b67", "color_range": "tv"}],
                     "format": {"tags": {video.QR: "1",
                                         video.REFERENCE: '{"appliedToPixels":false}',
                                         video.CAPTURE: '{"lutApplied":"1"}'}}}

    def test_independent_tags(self):
        with redirect_stdout(StringIO()):
            self.assertEqual(video.compare(self.data, self.data), 0)
            for key in (video.QR, video.REFERENCE, video.CAPTURE):
                result = deepcopy(self.data)
                del result["format"]["tags"][key]
                self.assertEqual(video.compare(self.data, result), 1)

    def test_changed_tracks(self):
        with redirect_stdout(StringIO()):
            for key, value in (("color_transfer", "bt709"), ("color_range", "pc"),
                               ("side_data_list", [{"rotation": 90, "displaymatrix": "rotated"}])):
                result = deepcopy(self.data)
                result["streams"][0][key] = value
                self.assertEqual(video.compare(self.data, result), 1)

    def test_invalid_flags(self):
        for key, value in ((video.QR, "0"), (video.REFERENCE, '{"appliedToPixels":"false"}')):
            result = deepcopy(self.data)
            result["format"]["tags"][key] = value
            with self.assertRaises(ValueError):
                video.snapshot(result)

    def test_no_user_values_in_report(self):
        result = deepcopy(self.data)
        result["format"]["tags"][video.CAPTURE] = '{"private":"secret"}'
        report = StringIO()
        with redirect_stdout(report):
            self.assertEqual(video.compare(self.data, result), 1)
        self.assertNotIn("secret", report.getvalue())

    def test_multiple_tracks(self):
        self.data["streams"].append({})
        with self.assertRaises(ValueError):
            video.snapshot(self.data)

    def test_capture_matches_encoder_string_contract(self):
        for text in ('{"a":"1","a":"2"}', '{"a":"1","\\u0061":"2"}',
                     '{"lutApplied":0}', '{"x":"' + 'a' * 65536 + '"}'):
            self.data["format"]["tags"][video.CAPTURE] = text
            with self.assertRaises(ValueError):
                video.snapshot(self.data)

    def test_mov_readback_uses_library_roles(self):
        look = "shotguide-golden_years_film"
        rendered = dict(metric="saved_asset", capture_count="1", capture_original="false",
                        lutRecipeVersion="1", lutScope="full_frame", lutIdentifier=look,
                        lutIntensity="0.8", lutApplied="1", pts_regressions="0",
                        decoded_encoded_output_pts_match="true", audio_samples="4", decoded_frames="3")
        original = dict(rendered, capture_original="true", lutApplied="0")
        report = dict(request_id="CRTSAV1005", mode="video", status="completed", completed_cycles=1,
                      measurements=[rendered, original])
        with redirect_stdout(StringIO()):
            video.verify_recording(report, "horizon", look, 0.8)
            for key, bad in (("lutApplied", "1"), ("capture_count", "2"), ("capture_original", "false"),
                             ("outputRole", "processed"), ("pts_regressions", "1"), ("audio_samples", "0")):
                report["measurements"] = [rendered, {**original, key: bad}]
                with self.subTest(key=key), self.assertRaises(ValueError):
                    video.verify_recording(report, "horizon", look, 0.8)
            report["measurements"] = [rendered]
            video.verify_recording(report, "live", look, 0.8)
            report["settings"] = "hdrEnabled: true"
            with self.assertRaises(ValueError):
                video.verify_recording(report, "live", look, 0.8, require_hlg=True)
            rendered.update(color_primaries="ITU_R_2020", transfer_function="ITU_R_2100_HLG",
                            ycbcr_matrix="ITU_R_2020")
            video.verify_recording(report, "live", look, 0.8, require_hlg=True)
            rendered["ycbcr_matrix"] = "ITU_R_601_4"
            with self.assertRaises(ValueError):
                video.verify_recording(report, "live", look, 0.8, require_hlg=True)
            with self.assertRaises(ValueError):
                video.verify_recording(report, "horizon", look, 0.8)

    def test_whole_copy_retains_fractional_timing_and_frames(self):
        self.data["streams"][0]["time_base"] = "1/30000"
        self.data["packets"] = [dict(pts=i*1001, duration=1001, data_hash="SHA256:" + str(i)*64)
                                for i in (0, 2, 1)]
        result = deepcopy(self.data)
        result["streams"][0]["time_base"] = "1/60000"
        for packet in result["packets"]:
            packet["pts"] = 9 + packet["pts"]*2
            packet["duration"] *= 2
        with redirect_stdout(StringIO()):
            self.assertEqual(video.compare(self.data, result, True), 0)
            for key, value in (("pts", 4012), ("duration", 2000), ("data_hash", "SHA256:"+"f"*64)):
                edited = deepcopy(result)
                edited["packets"][1][key] = value
                self.assertEqual(video.compare(self.data, edited, True), 1)
            result["packets"].pop()
            self.assertEqual(video.compare(self.data, result, True), 1)
            result["packets"].clear()
            with self.assertRaises(ValueError):
                video.compare(self.data, result, True)


    def test_audio_sync_relative_to_video_and_track_order(self):
        self.data["streams"][0]["time_base"] = "1/30000"
        self.data["packets"] = [dict(pts=3000, dts=998, duration=1001, data_hash="SHA256:"+"a"*64)]
        self.data["audio"] = {
            "streams": [dict(index=i, time_base="1/48000", channels=2) for i in [1, 2]],
            "packets": [dict(stream_index=i, pts=4800+i, duration=1024, data_hash="SHA256:"+str(i)*64)
                        for i in [1, 2]]}
        other = deepcopy(self.data)
        other["packets"][0].update(pts=6000, dts=3998)
        other["audio"]["packets"].reverse()
        for packet in other["audio"]["packets"]:
            packet["pts"] += 4800
        with redirect_stdout(StringIO()):
            self.assertEqual(video.compare(self.data, other, True), 0)
            for field, value in (("pts", 9603), ("duration", 1000), ("data_hash", "SHA256:"+"b"*64),
                                 ("side_data_list", [{"skip_samples": 5}])):
                edited = deepcopy(other)
                edited["audio"]["packets"][0][field] = value
                self.assertEqual(video.compare(self.data, edited, True), 1)
            changed = deepcopy(other)
            changed["packets"][0]["dts"] += 1
            self.assertEqual(video.compare(self.data, changed, True), 1)
            other["audio"]["streams"].reverse()
            self.assertEqual(video.compare(self.data, other, True), 1)
            del other["audio"]
            self.assertEqual(video.compare(self.data, other, True), 1)
