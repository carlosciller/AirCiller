"""Verify build prerequisites in a disposable checkout, without downloads."""

import hashlib
import os
from pathlib import Path
import shutil
import subprocess
import tarfile
import tempfile
import unittest
import zipfile


ROOT = Path(__file__).resolve().parents[1]


class DevelopmentToolsTest(unittest.TestCase):
    def setUp(self):
        scratch = tempfile.TemporaryDirectory(prefix="AirCiller tools ")
        self.addCleanup(scratch.cleanup)
        # Match the scripts' physical project root even when TMPDIR uses /var.
        self.root = Path(scratch.name).resolve(strict=True)
        self.scripts = self.root / "Scripts"
        self.scripts.mkdir()
        for script in ("bootstrap_engine.sh", "bootstrap_sparkle.sh", "build_managed_components.sh",
                       "bootstrap_dependencies.sh", "check_vendor.py", "requirements_lock.sh", "development_tools.zsh"):
            shutil.copyfile(ROOT / "Scripts" / script, self.scripts / script)
        shutil.copyfile(ROOT / ".node-version", self.root / ".node-version")
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.tool(self.bin / "curl", "exit 47")
        self.env = {"PATH": f"{self.bin}:/usr/bin:/bin"}
        self.dependencies = self.root / ".build/dependencies"
        self.engine = self.dependencies / "AirCillerEngine-ffmpeg-9.0.1-python-3.13.15"
        self.python = self.engine / "airplay/python/bin/python3"
        self.trusted = ROOT / ".build/dependencies" / self.engine.name

    @staticmethod
    def tool(file, body):
        file.parent.mkdir(parents=True, exist_ok=True)
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o700)

    def script(self, name, *args, **env):
        return subprocess.run(
            ["/bin/zsh", self.scripts / name, *args], cwd=self.root, env={**self.env, **env},
            text=True, capture_output=True, timeout=10,
        )

    def complete_engine(self):
        shutil.copytree(self.trusted / "ffmpeg", self.engine / "ffmpeg")
        (self.engine / "airplay").symlink_to(self.trusted / "airplay")

    def test_python_alone_is_not_a_valid_cached_engine(self):
        self.tool(self.python, "echo 'Python 3.13.15'")
        result = self.script("bootstrap_engine.sh")
        self.assertEqual(result.returncode, 47, result)

    def test_interrupted_download_never_occupies_the_archive_path(self):
        self.tool(self.bin / "curl", """
while [ "$#" -gt 0 ]; do
    if [ "$1" = --output ]; then
        echo truncated > "$2"
        exit 18
    fi
    shift
done
exit 99
""")
        for name, directory in (("engine", self.dependencies / "downloads"),
                                ("sparkle", self.root / ".build/downloads")):
            with self.subTest(name=name):
                result = self.script(f"bootstrap_{name}.sh")
                self.assertEqual(result.returncode, 18, result)
                self.assertEqual(list(directory.iterdir()), [])
        result = self.script("build_managed_components.sh", "airplay")
        self.assertEqual(result.returncode, 18, result)
        components = self.root / ".build/managed-components"
        self.assertEqual(list((components / "downloads").iterdir()), [])
        self.assertFalse(any(components.glob("*.staging.*")))

    def test_importable_but_stale_vendor_cannot_replace_the_previous_install(self):
        packages = ("pyatv", "aiohttp", "requests", "zeroconf")
        (self.root / "requirements.lock").write_text("".join(f"{p}==1.0\n" for p in packages))
        (self.scripts / "build_pip.py").write_text("""
import os
from pathlib import Path
import sys
target = Path(sys.argv[sys.argv.index("--target") + 1])
for name in ("pyatv", "aiohttp", "requests", "zeroconf"):
    version = os.getenv("FIXTURE_VERSION", "1.0") if name == "pyatv" else "1.0"
    (target / f"{name}.py").touch()
    folder = target / f"{name}-{version}.dist-info"
    folder.mkdir()
    (folder / "METADATA").write_text(f"Metadata-Version: 2.1\\nName: {name}\\nVersion: {version}\\n")
""")
        current = self.root / "VendorPython"
        current.mkdir()
        (current / "prior").touch()
        env = {"AIRCILLER_PYTHON": str(self.trusted / "airplay/python/bin/python3")}
        result = self.script("bootstrap_dependencies.sh", FIXTURE_VERSION="0.9", **env)
        self.assertNotEqual(result.returncode, 0, result)
        self.assertIn("pyatv", result.stderr)
        self.assertTrue((current / "prior").is_file())
        self.assertFalse(list(self.root.rglob("VendorPython.stag*")))
        result = self.script("bootstrap_dependencies.sh", **env)
        self.assertEqual(result.returncode, 0, result)
        self.assertTrue((current / "pyatv.py").is_file())
        self.assertFalse((current / "prior").exists())

    def test_failed_compression_preserves_the_previous_package(self):
        components = self.root / ".build/managed-components"
        previous = components / "output/airplay-python-3.13.15-macos-arm64.zip"
        previous.parent.mkdir(parents=True)
        previous.write_text("verified")
        archive = components / "downloads/cpython-3.13.15+20260807-aarch64-apple-darwin-install_only_stripped.tar.gz"
        archive.parent.mkdir()
        self.tool(self.root / "python/bin/python3", "exit 0")
        with tarfile.open(archive, "w:gz") as source:
            source.add(self.root / "python", arcname="python")
        script = self.scripts / "build_managed_components.sh"
        actual = hashlib.sha256(archive.read_bytes()).hexdigest()
        script.write_text(script.read_text().replace(
            "dbadb0ffe46f8bace50daaf8a0c5fc6903c003690776da9eb5269e33c856bb53", actual))
        for code in (9, 0):
            with self.subTest(code=code):
                self.tool(self.bin / "ditto", f'for dest; do :; done\necho partial > "$dest"\nexit {code}')
                result = self.script(script.name, "airplay")
                self.assertNotEqual(result.returncode, 0, result)
                if code:
                    self.assertEqual(result.returncode, code)
                self.assertEqual(previous.read_text(), "verified")
                self.assertEqual(set(components.iterdir()), {previous.parent, archive.parent})
        (self.bin / "ditto").unlink()
        result = self.script(script.name, "airplay")
        self.assertEqual(result.returncode, 0, result)
        with zipfile.ZipFile(previous) as package:
            self.assertEqual(package.read("airplay/VERSION"), b"3.13.15\n")
        self.assertIn(hashlib.sha256(previous.read_bytes()).hexdigest(), result.stdout)
        self.assertEqual(set(components.iterdir()), {previous.parent, archive.parent})

    def test_bad_hash_leaves_the_existing_file_and_links_alone(self):
        downloads = self.dependencies / "downloads"
        downloads.mkdir(parents=True)
        archive = downloads / "ffmpeg-9.0.1-macos-arm64.zip"
        archive.write_text("previous")
        self.tool(self.bin / "curl", "exit 0")
        self.assertEqual(self.script("bootstrap_engine.sh").returncode, 3)
        self.assertEqual(list(downloads.iterdir()), [archive])
        self.assertEqual(archive.read_text(), "previous")
        original = self.root / "original"
        archive.rename(original)
        archive.symlink_to(original)
        self.tool(self.bin / "curl", "exit 47")
        self.assertEqual(self.script("bootstrap_engine.sh").returncode, 3)
        self.assertTrue(archive.is_symlink())
        self.assertEqual(original.read_text(), "previous")

    def test_empty_framework_is_not_a_valid_cached_updater(self):
        sparkle = self.dependencies / "Sparkle-2.9.6"
        (sparkle / "Sparkle.framework").mkdir(parents=True)
        for name in ("sign_update", "generate_keys", "generate_appcast"):
            self.tool(sparkle / "bin" / name, "exit 0")
        result = self.script("bootstrap_sparkle.sh")
        self.assertEqual(result.returncode, 47, result)

    def test_failed_install_restores_the_original_directory(self):
        destination = self.dependencies / "Example"
        destination.mkdir(parents=True)
        (destination / "original").touch()
        self.tool(self.bin / "mv", """
case "$1" in
    */new) exit 1 ;;
    *) exec /bin/mv "$@" ;;
esac
""")
        (self.scripts / "install.sh").write_text("""
set -euo pipefail
project_dir="$PWD"
source Scripts/development_tools.zsh
prepare() { touch "$1/ready" }
install_distribution "$1" prepare
""")
        result = self.script("install.sh", destination)
        self.assertEqual(result.returncode, 1, result)
        self.assertEqual(list(destination.iterdir()), [destination / "original"])
        self.assertEqual(list(self.dependencies.iterdir()), [destination])

    def test_never_run_a_replaced_binary_even_if_it_claims_the_pinned_version(self):
        self.complete_engine()
        result = self.script("bootstrap_engine.sh")
        self.assertEqual(result.returncode, 0, result)
        self.assertEqual(result.stdout.strip(), str(self.engine))
        for name in ("ffmpeg", "ffprobe"):
            with self.subTest(name=name):
                binary = self.engine / "ffmpeg/bin" / name
                self.tool(binary, f"touch executed\necho '{name} version 9.0.1 Copyright'")
                result = self.script("bootstrap_engine.sh")
                self.assertEqual(result.returncode, 47, result)
                self.assertFalse((self.root / "executed").exists())
                shutil.copy2(self.trusted / "ffmpeg/bin" / name, binary)
        (self.engine / "ffmpeg/LICENSES/FFmpeg-LGPL-2.1.txt").unlink()
        self.assertEqual(self.script("bootstrap_engine.sh").returncode, 47)

    def test_lock_checks_the_actual_compiler_interpreter_before_invoking_pip(self):
        host = self.bin / "python3"
        self.tool(host, "echo 'Python 3.13.15'")
        compiler = self.dependencies / "requirements-tools-python-3.13.15-pip-26.2.2-pip-tools-7.6.1/bin/python"
        self.tool(compiler, """
case "$*" in
    *"-m pip"*) touch invoked-pip ;;
esac
echo 'Python 3.13.18'
""")
        result = self.script("requirements_lock.sh", "check", AIRCILLER_PYTHON=str(host))
        self.assertEqual(result.returncode, 3, result)
        self.assertFalse((self.root / "invoked-pip").exists())
        self.assertIn("Python 3.13.15", result.stderr)

    def test_exact_python_from_path_beats_an_incompatible_installation(self):
        wrong = self.bin / "python3.13"
        self.tool(wrong, "echo 'Python 3.13.18'")
        self.tool(self.bin / "python3", """
case "$*" in
    --version) echo 'Python 3.13.15' ;;
    *"-m venv --without-pip"*) exit 51 ;;
    *) exit 99 ;;
esac
""")
        result = self.script("requirements_lock.sh", "check", CI="true")
        self.assertEqual(result.returncode, 51, result)
        override = self.script("requirements_lock.sh", "check", AIRCILLER_PYTHON=str(wrong))
        self.assertEqual(override.returncode, 2, override)

    def test_node_is_pinned_and_invalid_overrides_fail_closed(self):
        version = "v" + (self.root / ".node-version").read_text().strip()
        node = self.bin / "node"
        cached = self.dependencies / f"node-{version}-darwin-arm64/bin/node"
        self.tool(node, f"echo '{version}'")
        self.tool(cached, f"touch executed\necho '{version}'")
        resolver = self.scripts / "node.sh"
        resolver.write_text('set -euo pipefail\nproject_dir="$PWD"\nsource Scripts/development_tools.zsh\nresolve_node\n')
        self.assertEqual(self.script("node.sh", CI="true").stdout.strip(), str(node))
        self.assertEqual(self.script("node.sh", AIRCILLER_NODE="/missing").returncode, 2)
        self.tool(node, f"echo '{version}'\nexit 1")
        self.assertEqual(self.script("node.sh").returncode, 2)
        self.assertFalse((self.root / "executed").exists())


if __name__ == "__main__":
    unittest.main()
