import importlib.util
import unittest
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "pair", Path(__file__).parents[1] / "check_bokki_pair.py")
pair = importlib.util.module_from_spec(spec)
spec.loader.exec_module(pair)


class PairTests(unittest.TestCase):
    def setUp(self):
        self.look = "shotguide-golden_years_film"
        fields = dict(type="public.jpeg", lutIdentifier=self.look, lutIntensity="0.8",
                      lutScope="full_frame", lutRecipeVersion="1")
        self.original = dict(fields, role="original", lutApplied="0")
        self.processed = dict(fields, role="processed", outputRole="processed", lutApplied="1")

    def check(self, *rows, kind="jpeg"):
        pair.verify(dict(status="completed", rows=list(rows)), kind, self.look, 0.8)

    def test_roles_are_independent_of_save_order(self):
        self.check(self.processed, self.original)
        for rows in ([self.original], [self.original, self.original], [self.processed, self.processed]):
            with self.assertRaises(ValueError):
                self.check(*rows)

    def test_mislabeled_result(self):
        for key, value in (("lutApplied", "0"), ("outputRole", "original"), ("lutIntensity", "nan"),
                           ("lutScope", "regions"), ("lutIdentifier", "identity"), ("type", "public.heic")):
            with self.subTest(key=key), self.assertRaises(ValueError):
                self.check(self.original, {**self.processed, key: value})

    def test_handoff_requires_same_model_and_exact_fields_and_omits_private_data(self):
        def report(*rows):
            return dict(status="completed", environment=dict(device_model="test"), rows=list(rows))

        jpeg = report(self.processed, dict(self.original, location="private"))
        heif = report(*(dict(row, type="public.heic") for row in (self.original, self.processed)))
        raw = dict(type="public.heic", author="cam", engine="appleCIRAW", frames="1", stack="off", ev="0.2")
        natural = report(dict(raw, role="original"), dict(raw, role="processed", lutIdentifier=self.look,
                         lutIntensity="0.8"), dict(role="dng", type="com.adobe.raw-image",
                         matches="true", sameCaptureTime="true"))
        def send():
            return pair.handoff(heif, jpeg, natural, self.look, 0.8)

        self.assertEqual(send(), [{k: v for k, v in row.items() if k not in ("type", "role")}
                                  for row in (self.original, self.processed)])
        for obj, key, bad in ((natural["environment"], "device_model", "other"),
                              (natural["rows"][2], "sameCaptureTime", "false"),
                              (heif["rows"][0], "lutIntensity", "0.80"),
                              (heif["rows"][1], "lutIntensity", 0.8)):
            with self.subTest(key=key):
                value = obj[key]
                obj[key] = bad
                with self.assertRaises(ValueError):
                    send()
                obj[key] = value
        del heif["rows"][1]["outputRole"]
        with self.assertRaises(ValueError):
            send()

    def test_natural_requires_dng_and_consistent_recipe(self):
        raw = dict(type="public.heic", author="cam", engine="appleCIRAW", frames="1", stack="off", ev="0.2")
        original = dict(raw, role="original")
        result = dict(raw, role="processed", lutIdentifier=self.look, lutIntensity="0.8")
        dng = dict(role="dng", type="com.adobe.raw-image", matches="true", sameCaptureTime="true")
        self.check(result, dng, original, kind="natural")
        for bad in (dict(result, ev="0.1"), dict(result, frames="3"), dict(result, engine="other")):
            with self.assertRaises(ValueError):
                self.check(original, bad, dng, kind="natural")
        for bad in (dict(dng, matches="false"), dict(dng, type="public.jpeg"),
                    dict(dng, sameCaptureTime="false"), {k: v for k, v in dng.items() if k != "sameCaptureTime"}):
            with self.subTest(dng=bad), self.assertRaises(ValueError):
                self.check(original, result, bad, kind="natural")
