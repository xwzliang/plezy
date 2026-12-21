import plistlib
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

import install_macos


class InstallMacOSTest(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        root = Path(folder.name)
        self.source = root / "build" / "Plezy.app"
        self.destination = root / "Applications" / "Plezy.app"
        for app, version in [(self.source, "new"), (self.destination, "old")]:
            contents = app / "Contents"
            contents.mkdir(parents=True)
            (contents / "Info.plist").write_bytes(
                plistlib.dumps({"CFBundleIdentifier": "com.edde746.plezy"})
            )
            (app / version).touch()

    def assert_installed(self, version):
        self.assertEqual(list(self.destination.parent.iterdir()), [self.destination])
        self.assertTrue((self.destination / version).is_file())

    @patch.object(install_macos, "stage_build", shutil.copytree)
    @patch.object(install_macos, "verify")
    def test_replaces_whole_bundle(self, verify):
        install_macos.install(self.source, self.destination)
        verify.assert_called_once_with(self.destination)
        self.assert_installed("new")
        self.assertFalse((self.destination / "old").exists())

    @patch.object(install_macos, "stage_build", side_effect=OSError("copy failed"))
    def test_staging_failure_preserves_installed_app(self, _stage):
        with self.assertRaisesRegex(OSError, "copy failed"):
            install_macos.install(self.source, self.destination)
        self.assert_installed("old")

    @patch.object(install_macos, "stage_build", shutil.copytree)
    @patch.object(install_macos, "verify", side_effect=OSError("invalid signature"))
    def test_failed_verification_restores_previous_app(self, _verify):
        with self.assertRaisesRegex(OSError, "invalid signature"):
            install_macos.install(self.source, self.destination)
        self.assert_installed("old")

    def test_rejects_unrelated_app(self):
        (self.destination / "Contents/Info.plist").write_bytes(
            plistlib.dumps({"CFBundleIdentifier": "example.other"})
        )
        with self.assertRaisesRegex(ValueError, "Unexpected bundle identifier"):
            install_macos.install(self.source, self.destination)
        self.assert_installed("old")


if __name__ == "__main__":
    unittest.main()
