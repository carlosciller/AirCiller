"""Verify the installed distributions against AirCiller's single-platform lock."""
import importlib
from importlib.metadata import distributions
from pathlib import Path
import re
import sys


def register(versions, name, version):
    if not name or not version:
        raise ValueError("Missing package name or version")
    key = re.sub(r"[-_.]+", "-", name).lower()
    if key in versions:
        raise ValueError(f"Duplicate package: {key}")
    versions[key] = version


def verify(vendor):
    if vendor.is_symlink() or not vendor.is_dir():
        raise ValueError("Expected a local VendorPython directory")
    vendor = vendor.resolve()
    lock = Path(__file__).resolve().parents[1] / "requirements.lock"
    expected = {}
    for line in lock.read_text(encoding="utf-8").splitlines():
        if not line or line.startswith(("#", " ")):
            continue
        match = re.fullmatch(r"([\w.-]+)==([\w.+!-]+)(?: \\)?", line)
        if not match:
            raise ValueError(f"Expected a pinned requirement: {line}")
        register(expected, *match.groups())
    actual = {}
    for package in distributions(path=[str(vendor)]):
        register(actual, package.name, package.version)
    if not expected or actual != expected:
        different = sorted(name for name in actual.keys() | expected.keys() if actual.get(name) != expected.get(name))
        raise ValueError("VendorPython differs from requirements.lock: " + ", ".join(different))

    # A globally installed package must not satisfy this smoke test.
    sys.path.insert(0, str(vendor))
    for name in ("pyatv", "aiohttp", "requests", "zeroconf"):
        module = importlib.import_module(name)
        if not module.__file__ or not Path(module.__file__).resolve().is_relative_to(vendor):
            raise ValueError(f"{name} did not load from VendorPython")


if __name__ == "__main__":
    try:
        verify(Path(sys.argv[1]))
    except (ValueError, ImportError, OSError) as error:
        raise SystemExit(f"{error}. Run ./Scripts/bootstrap_dependencies.sh.") from error
