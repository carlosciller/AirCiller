"""Exercise package-retirement decisions without GitHub or an installed app."""
from pathlib import Path
import json
import plistlib
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch
import zipfile

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "Scripts"))
import release_storage as storage


class ReleaseStorageTest(unittest.TestCase):
    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.root = Path(temp.name) / "releases"
        self.root.mkdir()
        self.app = self.root.parent / "AirCiller.app"
        self.executable = self.app / "Contents" / "MacOS" / "AirCiller"
        self.executable.parent.mkdir(parents=True)
        self.executable.write_bytes(b"synthetic executable")
        (self.app / "Contents" / "Info.plist").write_bytes(plistlib.dumps({
            "CFBundleIdentifier": "local.carlosciller.AirCiller",
            "CFBundleShortVersionString": "0.20.3", "CFBundleVersion": "84",
        }))
        self.current = self.root / "AirCiller-0.20.3-84.zip"
        self.old = self.root / "rollback" / "AirCiller-0.20.2-83.zip"
        self.old.parent.mkdir()
        self.releases = {}
        for file in (self.current, self.old):
            with zipfile.ZipFile(file, "x") as archive:
                archive.write(self.executable, "AirCiller.app/Contents/MacOS/AirCiller")
            tag = "v" + storage.ASSET.fullmatch(file.name).group(1)
            with file.open("rb") as stream:
                sha = storage.digest(stream)
            self.releases[tag] = {
                "tag_name": tag, "draft": False, "prerelease": False, "published_at": "published",
                "assets": [{"name": file.name, "size": file.stat().st_size, "digest": "sha256:" + sha,
                            "state": "uploaded", "browser_download_url":
                            f"https://github.com/{storage.REPO}/releases/download/{tag}/{file.name}"}],
            }
        for mock in (patch.object(storage, "github_release", side_effect=self.releases.__getitem__),
                     patch.object(subprocess, "run"), patch("builtins.print")):
            mock.start()
            self.addCleanup(mock.stop)

    def test_explicit_close_out_leaves_only_receipt_and_reports(self):
        report = self.root / "report.md"
        report.write_text("keep")
        with self.assertRaises(ValueError):
            storage.preflight(self.root)
        storage.finish(self.root, self.app)
        self.assertTrue(self.old.exists() and self.current.exists())
        storage.finish(self.root, self.app, retire=True)
        self.assertFalse(self.old.exists() or self.current.exists())
        receipt = json.loads(self.current.with_suffix(".published.json").read_text())
        self.assertEqual([x["name"] for x in receipt], [self.current.name, self.old.name])
        self.assertEqual(report.read_text(), "keep")
        self.assertTrue(self.executable.is_file())
        storage.preflight(self.root)

    def test_missing_rollback_digest_keeps_both(self):
        del self.releases["v0.20.2"]["assets"][0]["digest"]
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())

    def test_draft_or_wrong_release_keeps_both(self):
        for key, value in [("draft", True), ("prerelease", True), ("tag_name", "v0.20.4")]:
            with patch.dict(self.releases["v0.20.3"], {key: value}), self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())

    def test_changed_installation_keeps_both(self):
        self.executable.write_bytes(b"other")
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())

    def test_invalid_signature_or_offline_keeps_both(self):
        with patch.object(subprocess, "run", side_effect=subprocess.CalledProcessError(1, "codesign")), \
                self.assertRaises(subprocess.CalledProcessError):
            storage.finish(self.root, self.app, retire=True)
        with patch.object(storage, "github_release", side_effect=TimeoutError), self.assertRaises(TimeoutError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())

    def test_no_link_or_unrelated_archive(self):
        self.old.unlink()
        self.old.symlink_to(self.current)
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.old.unlink()
        self.old.with_name("unrelated.zip").write_bytes(b"other")
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists())

    def test_no_orphan_retirement(self):
        self.current.unlink()
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.old.exists())


if __name__ == "__main__":
    unittest.main()
