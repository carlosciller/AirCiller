"""Keep a single pending AirCiller ZIP; retire only verified public copies."""
import argparse
import hashlib
import json
from pathlib import Path
import plistlib
import re
import stat
import subprocess
import sys
import zipfile

ASSET = re.compile(r"AirCiller-([0-9]+\.[0-9]+\.[0-9]+)-([1-9][0-9]*)\.zip")
REPO = "carlosciller/AirCiller"


def archives(root):
    # No recursion: prior app bundles, credentials, reports and unrelated files
    # are not candidates. A single named rollback ZIP may accompany an update.
    found = []
    for folder in (root, root / "rollback"):
        if folder.is_symlink() or (folder.exists() and not folder.is_dir()):
            raise ValueError(f"Expected a local directory: {folder.name}")
        items = list(folder.glob("*.zip"))
        if len(items) > 1:
            raise ValueError(f"Multiple pending archives in {folder.name}. Review manually.")
        for item in items:
            info = item.lstat()
            if (not ASSET.fullmatch(item.name) or not stat.S_ISREG(info.st_mode)
                    or info.st_nlink != 1 or info.st_size <= 0):
                raise ValueError(f"Unrecognized or linked archive: {item.name}")
            found.append(item)
    return found


def preflight(root):
    if any(item.parent == root for item in archives(root)):
        raise ValueError("A release ZIP is pending. Reuse it or finish its verified update first.")


def github_release(tag):
    return json.loads(subprocess.check_output([
        "gh", "api", "--hostname", "github.com", f"repos/{REPO}/releases/tags/{tag}"
    ], timeout=30))


def fingerprint(item):
    info = item.lstat()
    return info.st_dev, info.st_ino, info.st_size, info.st_mtime_ns, info.st_ctime_ns, info.st_nlink


def digest(file):
    sha = hashlib.sha256()
    for block in iter(lambda: file.read(1024 * 1024), b""):
        sha.update(block)
    return sha.hexdigest()


def public_copy(item):
    tag = "v" + ASSET.fullmatch(item.name).group(1)
    release = github_release(tag)
    candidates = [asset for asset in release["assets"] if asset["name"] == item.name]
    if (release["tag_name"] != tag or release["draft"] is not False or release["prerelease"] is not False
            or not release["published_at"] or len(candidates) != 1):
        raise ValueError(f"No unique published release for {item.name}")
    asset = candidates[0]
    url = f"https://github.com/{REPO}/releases/download/{tag}/{item.name}"
    with item.open("rb") as stream:
        sha = digest(stream)
    if (asset["state"] != "uploaded" or asset["browser_download_url"] != url
            or asset["size"] != item.stat().st_size or asset.get("digest") != "sha256:" + sha):
        raise ValueError(f"No exact public copy of {item.name}")
    return {"name": item.name, "url": url, "sha256": sha, "bytes": asset["size"]}


def verify_install(current, app):
    version, build = ASSET.fullmatch(current.name).groups()
    contents = app / "Contents"
    info = plistlib.loads((contents / "Info.plist").read_bytes())
    if (app.name != "AirCiller.app" or app.is_symlink()
            or info.get("CFBundleIdentifier") != "local.carlosciller.AirCiller"
            or info.get("CFBundleShortVersionString") != version or info.get("CFBundleVersion") != build):
        raise ValueError("Installed app does not match the pending update")
    subprocess.run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)], check=True, timeout=60)
    with zipfile.ZipFile(current) as archive, archive.open("AirCiller.app/Contents/MacOS/AirCiller") as packaged:
        with (contents / "MacOS/AirCiller").open("rb") as installed:
            if digest(packaged) != digest(installed):
                raise ValueError("Installed executable differs from release")


def finish(root, app, retire=False):
    items = archives(root)
    if not items or items[0].parent != root:
        raise ValueError("No current ZIP; never retire a rollback by itself")
    current = items[0]
    if len(items) == 2:
        builds = [int(ASSET.fullmatch(item.name).group(2)) for item in items]
        if builds[1] >= builds[0]:
            raise ValueError("Rollback must be an earlier build")
    observed = {item: fingerprint(item) for item in items}
    records = [public_copy(item) for item in items]
    verify_install(current, app)
    if archives(root) != items or any(fingerprint(p) != observed[p] for p in items):
        raise ValueError("Release directory changed during verification")
    print(json.dumps(records, indent=2))
    if not retire:
        return
    receipt = current.with_suffix(".published.json")
    with receipt.open("x") as handle:
        json.dump(records, handle, indent=2)
        handle.write("\n")
    for item in items:
        if fingerprint(item) != observed[item]:
            raise ValueError("Archive changed before retirement")
        item.unlink()
        print(f"Retired {item.name}; recovery URL and digest in {receipt.name}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--preflight", action="store_true")
    action.add_argument("--installed", type=Path, metavar="AIRCILLER_APP")
    parser.add_argument("--retire-after-verified-update", action="store_true",
                        help="Confirm public downloads, signatures, relaunch, library and preferences passed")
    args = parser.parse_args()
    root = Path(__file__).resolve().parents[1] / ".build" / "releases"
    if root.parent.is_symlink():
        parser.error("Linked build directory")
    if args.preflight:
        if args.retire_after_verified_update:
            parser.error("Preflight is read-only")
        preflight(root)
    else:
        finish(root, args.installed, args.retire_after_verified_update)


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, subprocess.SubprocessError, zipfile.BadZipFile) as exc:
        sys.exit(f"Release storage: {exc}")
