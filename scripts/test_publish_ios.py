import hashlib
import plistlib
import tempfile
import unittest
import zipfile
from pathlib import Path
from unittest.mock import Mock

from publish_ios import publish, resolve_tag, validate_ipa


class PublishIosTest(unittest.TestCase):
    tag = "v2.26.0-infuse.10"
    commit = "abc"
    ipa = b"the built IPA"

    def setUp(self):
        self.release = {
            "id": 5,
            "tag_name": self.tag,
            "draft": True,
            "assets": [],
            "html_url": "https://example.com/release",
        }
        self.asset = {
            "state": "uploaded",
            "name": "plezy-ios.ipa",
            "size": len(self.ipa),
            "digest": "sha256:" + hashlib.sha256(self.ipa).hexdigest(),
            "browser_download_url": "https://example.com/plezy-ios.ipa",
        }

    def test_increments_remote_number_and_reuses_annotated_tag_on_retry(self):
        refs = {"v2.26.0-infuse.9": "prev", "v2.25.0-infuse.25": "old"}
        self.assertEqual(resolve_tag("auto", "2.26.0+160", self.commit, refs), self.tag)
        refs[self.tag] = "tag-object"
        refs[self.tag + "^{}"] = self.commit
        self.assertEqual(resolve_tag("auto", "2.26.0+160", self.commit, refs), self.tag)
        with self.assertRaises(ValueError):
            resolve_tag(self.tag, "2.26.0+160", "different", refs)

    def test_publishes_only_after_upload(self):
        public = dict(self.release, draft=False, assets=[self.asset])
        request = Mock(side_effect=[[], self.release, self.asset, public])
        publish(request, self.tag, self.commit, "notes", self.ipa)
        draft = request.call_args_list[1].args[2]
        self.assertTrue(draft["draft"])
        self.assertEqual(draft["target_commitish"], self.commit)
        self.assertEqual(
            request.call_args_list[2].args, ("POST", "/5/assets?name=plezy-ios.ipa", self.ipa)
        )
        request.assert_called_with("PATCH", "/5", {"draft": False, "make_latest": "true"})

    def test_existing_upload_can_be_published_without_reupload(self):
        self.release["assets"] = [self.asset]
        request = Mock(side_effect=[[self.release], dict(self.release, draft=False)])
        publish(request, self.tag, self.commit, "notes", self.ipa)
        self.assertEqual([c.args[0] for c in request.call_args_list], ["GET", "PATCH"])

    def test_mismatched_upload_stays_in_draft(self):
        request = Mock(side_effect=[[self.release], dict(self.asset, digest="sha256:bad")])
        with self.assertRaisesRegex(ValueError, "does not match"):
            publish(request, self.tag, self.commit, "notes", self.ipa)
        self.assertEqual(request.call_count, 2)

    def test_universal_ipa_matches_version_and_device_family(self):
        with tempfile.TemporaryDirectory() as directory:
            path = Path(directory) / "test.ipa"
            for family in ([1, 2], [1]):
                with zipfile.ZipFile(path, "w") as archive:
                    info = {
                        "CFBundleIdentifier": "com.edde746.plezy",
                        "CFBundleShortVersionString": "2.26.0",
                        "CFBundleVersion": "160",
                        "UIDeviceFamily": family,
                    }
                    archive.writestr("Payload/Plezy.app/Info.plist", plistlib.dumps(info))
                    archive.writestr("Payload/Plezy.app/Plezy", self.ipa)
                    archive.writestr("Payload/Plezy.app/Frameworks/App.framework/App", self.ipa)
                if family == [1, 2]:
                    validate_ipa(path, "2.26.0+160")
                    with self.assertRaises(ValueError):
                        validate_ipa(path, "2.26.0+161")
                else:
                    with self.assertRaises(ValueError):
                        validate_ipa(path, "2.26.0+160")


if __name__ == "__main__":
    unittest.main()
