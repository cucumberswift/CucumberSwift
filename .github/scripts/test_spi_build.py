"""Unit tests for spi_build.py.

Run from the repository root:

  python3 -m unittest discover -s .github/scripts -v

The tests pass scheme listings in, so they need no Xcode. Only the standard library is used.
"""
import json
import os
import sys
import unittest

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import spi_build  # noqa: E402

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

NAMED = """version: 1
builder:
  configs:
    - platform: ios
      scheme: Alpha
    - platform: tvos  # a comment
      scheme: "Beta"
external_links:
  documentation: "https://example.com"
"""


class ConfiguredSchemesTests(unittest.TestCase):
    def test_each_platform_gets_its_scheme(self):
        self.assertEqual(spi_build.configured_schemes(NAMED), {"ios": "Alpha", "tvos": "Beta"})

    def test_no_builder_names_no_scheme(self):
        self.assertEqual(spi_build.configured_schemes("version: 1\nexternal_links:\n  documentation: x\n"), {})

    def test_a_scheme_without_a_platform_applies_to_every_platform(self):
        schemes = spi_build.configured_schemes("builder:\n  configs:\n    - scheme: Gamma\n")
        self.assertEqual(spi_build.scheme_for("watchos", schemes), "Gamma")

    def test_the_platform_named_wins_over_the_default(self):
        schemes = {None: "Gamma", "ios": "Alpha"}
        self.assertEqual(spi_build.scheme_for("ios", schemes), "Alpha")
        self.assertEqual(spi_build.scheme_for("tvos", schemes), "Gamma")


class ChooseTests(unittest.TestCase):
    def test_a_single_scheme_is_built(self):
        self.assertEqual(spi_build.choose(["Only"]), "Only")

    def test_several_schemes_build_the_one_ending_in_package(self):
        self.assertEqual(spi_build.choose(["A", "B-Package", "C"]), "B-Package")

    def test_several_schemes_without_a_package_scheme_choose_none(self):
        self.assertIsNone(spi_build.choose(["A", "B"]))

    def test_no_schemes_choose_none(self):
        self.assertIsNone(spi_build.choose([]))


class ListedSchemesTests(unittest.TestCase):
    def test_a_project_listing(self):
        self.assertEqual(spi_build.listed_schemes(json.dumps({"project": {"schemes": ["A", "B"]}})), ["A", "B"])

    def test_a_workspace_listing(self):
        self.assertEqual(spi_build.listed_schemes(json.dumps({"workspace": {"schemes": ["P"]}})), ["P"])


class RepositoryTests(unittest.TestCase):
    def test_spi_yml_names_no_scheme_while_the_xcode_project_is_at_the_root(self):
        """xcodebuild opens the project at the root, which has no -Package scheme (#625)."""
        with open(os.path.join(ROOT, ".spi.yml"), encoding="utf-8") as spi:
            schemes = spi_build.configured_schemes(spi.read())
        self.assertTrue(os.path.isdir(os.path.join(ROOT, "CucumberSwift.xcodeproj")))
        self.assertEqual(schemes, {})


if __name__ == "__main__":
    unittest.main()
