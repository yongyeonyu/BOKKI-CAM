import importlib.util
import unittest
from contextlib import redirect_stdout
from io import StringIO
from pathlib import Path

spec = importlib.util.spec_from_file_location(
    "looks", Path(__file__).parents[1] / "check_bokki_looks.py")
looks = importlib.util.module_from_spec(spec)
spec.loader.exec_module(looks)


class LookTests(unittest.TestCase):
    def setUp(self):
        self.row = {"id": "rome", "name": "Rome", "levels": [[0] * 24 for _ in range(11)]}

    def test_catalog_scope(self):
        with redirect_stdout(StringIO()):
            ids = {"rome", "photo", "high"}
            args = (ids, {"photo"}, {"high"})
            self.assertEqual(looks.check(*args, ids, {"rome"}), 0)
            self.assertEqual(looks.check(*args, ids - {"photo"}, {"rome"}), 1)
            self.assertEqual(looks.check(*args, ids, {"high"}), 1)

    def test_duplicate(self):
        with self.assertRaisesRegex(ValueError, "중복"):
            looks.catalog_ids("Color", [self.row, self.row], {"rome": "Rome"})

    def test_name(self):
        with self.assertRaisesRegex(ValueError, "표시명"):
            looks.catalog_ids("Filter", [self.row], {"rome": "Paris"})

    def test_levels(self):
        self.row["levels"].pop()
        with self.assertRaisesRegex(ValueError, "강도"):
            looks.check_palette([self.row])

    def test_patches(self):
        self.row["levels"][8].pop()
        with self.assertRaisesRegex(ValueError, "강도 8 패치"):
            looks.check_palette([self.row])

    def test_rgb(self):
        self.row["levels"][10][23] = 0xFFFFFF
        looks.check_palette([self.row])
        for value in (True, -1, 0x1000000, 0.5, None):
            self.row["levels"][10][23] = value
            with self.subTest(value=value), self.assertRaisesRegex(ValueError, "RGB"):
                looks.check_palette([self.row])

    def test_zero_strength(self):
        other = dict(self.row, id="other", levels=[[1] * 24] + self.row["levels"][1:])
        with self.assertRaisesRegex(ValueError, "강도 0"):
            looks.check_palette([self.row, other])
