"""Keep the production and harness phone/iPad orientation contracts aligned."""
import re
import unittest
from pathlib import Path

IOS = Path(__file__).resolve().parents[1]


class OrientationPolicyTests(unittest.TestCase):
    def test_phone_landscape_and_ipad_resizing(self):
        landscape = {"UIInterfaceOrientationLandscapeLeft", "UIInterfaceOrientationLandscapeRight"}
        all_orientations = landscape | {"UIInterfaceOrientationPortrait", "UIInterfaceOrientationPortraitUpsideDown"}
        for project in (IOS / "project.yml", IOS / "tests/duo/project.yml"):
            source = project.read_text()
            for key, expected in (("UISupportedInterfaceOrientations", landscape),
                                  ("UISupportedInterfaceOrientations~ipad", all_orientations)):
                with self.subTest(project=project.name, key=key):
                    match = re.search(r"^        " + re.escape(key) + r":\n((?:          - .*\n)+)", source, re.MULTILINE)
                    assert match is not None, f"Missing orientation array: {key}"
                    self.assertEqual(set(re.findall(r"- (\w+)", match[1])), expected)
            self.assertNotIn("UIRequiresFullScreen:", source)

    def test_portrait_is_the_companion_profiles_choice(self):
        # A profile with companion.json adds the phone's Portrait to the generated Info.plist (after xcodegen writes it);
        # every other game keeps the template's landscape contract.
        source = (IOS / "tools/build_ipa.sh").read_text()
        match = re.search(
            r'if \[ -f "\$GD/companion\.json" \]; then\n'
            r'  if ! plutil -extract UISupportedInterfaceOrientations json -o - Gen/Info\.plist[^\n]*\n'
            r'    plutil -insert UISupportedInterfaceOrientations\.0 -string UIInterfaceOrientationPortrait -- Gen/Info\.plist', source)
        assert match is not None, "build_ipa.sh: the phone's Portrait must be added only for a companion.json profile"
        self.assertLess(source.index("xcodegen generate"), match.start(), "Portrait must be inserted after xcodegen generates Info.plist")
    def test_portrait_is_the_picture_follow_profiles_choice(self):
        # A profile whose adaptive view follows the picture's two shapes (picture_follow) adds the phone's Portrait to the generated Info.plist;
        # every other game keeps the template's landscape contract.
        source = (IOS / "tools/build_ipa.sh").read_text()
        match = re.search(r"if grep -qE '\^picture_follow[^']*' \"\$GD/game\.tsv\"; then\n[^\n]*UIInterfaceOrientationPortrait", source)
        self.assertIsNotNone(match, "build_ipa.sh: the phone's Portrait must be added only for a picture_follow profile")


if __name__ == "__main__":
    unittest.main()
