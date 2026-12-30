"""Exercise package-retirement decisions without GitHub or an installed app."""
from pathlib import Path
import json
import plistlib
import shutil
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

    def test_interrupted_retirement_reverifies_before_resuming(self):
        receipt = self.current.with_suffix(".published.json")
        unlink = Path.unlink

        def interrupt_after_one(item, *args, **kwargs):
            unlink(item, *args, **kwargs)
            if item in (self.current, self.old):
                raise InterruptedError("Interrupted after retiring one archive")

        with patch.object(Path, "unlink", interrupt_after_one), self.assertRaises(InterruptedError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists())
        self.assertFalse(self.old.exists())
        saved = receipt.read_bytes()
        with patch.dict(self.releases["v0.20.2"], draft=True), self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists())
        storage.finish(self.root, self.app, retire=True)
        self.assertFalse(self.current.exists())
        self.assertEqual(receipt.read_bytes(), saved)

    def test_receipt_collision_cannot_authorize_retirement(self):
        receipt = self.current.with_suffix(".published.json")
        for contents in ("{", "[]", '[{"name": "another archive"}]'):
            receipt.write_text(contents)
            with self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True)
            self.assertEqual(receipt.read_text(), contents)
        receipt.unlink()
        receipt.symlink_to(self.old)
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())

    def test_preexisting_exact_receipt_still_requires_a_matching_installation(self):
        receipt = self.current.with_suffix(".published.json")
        records = [storage.public_copy(item) for item in (self.current, self.old)]
        storage.write_receipt(receipt, records)
        self.executable.write_bytes(b"other")
        with self.assertRaises(ValueError):
            storage.finish(self.root, self.app, retire=True)
        self.assertTrue(self.current.exists() and self.old.exists())
        self.executable.write_bytes(b"synthetic executable")
        storage.finish(self.root, self.app, retire=True)
        self.assertFalse(self.old.exists() or self.current.exists())

    def extraction(self):
        cache = self.root.parent.resolve() / "Sparkle_generate_appcast"
        folder = cache / storage.public_copy(self.current)["sha256"]
        shutil.copytree(self.app / "Contents/MacOS", folder / "AirCiller.app/Contents/MacOS")
        return cache, folder

    def test_only_the_matching_closed_extraction_is_retired(self):
        cache, folder = self.extraction()
        unrelated = cache / ("f" * 64)
        unrelated.mkdir()
        with patch.object(subprocess, "run") as process:
            process.return_value = subprocess.CompletedProcess([], 1, b"", b"")
            storage.finish(self.root, self.app, sparkle_cache=cache)
            self.assertTrue(folder.exists())
            process.return_value = subprocess.CompletedProcess([], 0, b"123\n", b"")
            with self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True, sparkle_cache=cache)
            self.assertTrue(folder.exists() and self.current.exists() and self.old.exists())
            process.return_value = subprocess.CompletedProcess([], 1, b"", b"")
            storage.finish(self.root, self.app, retire=True, sparkle_cache=cache)
        self.assertFalse(folder.exists())
        self.assertTrue(unrelated.is_dir() and self.executable.is_file())

    def test_stray_file_changed_binary_and_link_all_block_cleanup(self):
        cache, folder = self.extraction()
        binary = folder / "AirCiller.app/Contents/MacOS/AirCiller"
        extra = folder / "report.txt"
        extra.write_text("not from the package")
        with patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 1, b"", b"")):
            with self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True, sparkle_cache=cache)
            self.assertEqual(extra.read_text(), "not from the package")
            extra.unlink()
            binary.write_bytes(b"x" * binary.stat().st_size)
            with self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True, sparkle_cache=cache)
            binary.unlink()
            binary.symlink_to(self.executable)
            with self.assertRaises(ValueError):
                storage.finish(self.root, self.app, retire=True, sparkle_cache=cache)
        self.assertEqual(self.executable.read_bytes(), b"synthetic executable")
        self.assertTrue(self.old.exists() and self.current.exists())


if __name__ == "__main__":
    unittest.main()
