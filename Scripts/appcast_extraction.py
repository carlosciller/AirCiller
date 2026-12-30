"""Verify one Sparkle 2.9.6 generate_appcast extraction, never the whole cache."""
import os
from pathlib import Path
import re
import stat
import subprocess
import zipfile


def _members(archive):
    files, directories = {}, set()
    for member in archive.infolist():
        name = member.filename.rstrip("/")
        if name.startswith("__MACOSX/") or name == "__MACOSX":
            continue  # ditto metadata, not files under the extracted bundle
        path = Path(name)
        if (not path.parts or path.parts[0] != "AirCiller.app" or ".." in path.parts
                or str(path) != name or path in files):
            raise ValueError("Unexpected update archive layout")
        directories.update(parent for parent in path.parents if parent.parts)
        if member.is_dir():
            directories.add(path)
        else:
            files[path] = member
    if "AirCiller.app/Contents/MacOS/AirCiller" not in archive.namelist() or directories.intersection(files):
        raise ValueError("Incomplete or ambiguous update archive")
    return files, directories


def _compare(stream, member, file):
    mode = member.external_attr >> 16
    info = file.lstat()
    if stat.S_ISLNK(mode) and stat.S_ISLNK(info.st_mode):
        return stream.read(4097) == os.fsencode(os.readlink(file))
    if (not stat.S_ISREG(info.st_mode) or stat.S_ISLNK(mode) or info.st_nlink != 1
            or info.st_size != member.file_size or (mode ^ info.st_mode) & 0o111):
        return False
    with file.open("rb") as cached:
        for block in iter(lambda: stream.read(1024 * 1024), b""):
            if cached.read(len(block)) != block:
                return False
        return not cached.read(1)


def _identity(path):
    info = path.lstat()
    return info.st_dev, info.st_ino, info.st_mode, info.st_size, info.st_mtime_ns, info.st_ctime_ns


def _inspect(folder, update):
    seen = {folder: _identity(folder)}
    with zipfile.ZipFile(update) as archive:
        files, directories = _members(archive)
        pending = [folder]
        while pending:
            for entry in pending.pop().iterdir():
                relative = entry.relative_to(folder)
                seen[entry] = _identity(entry)
                if stat.S_ISDIR(seen[entry][2]) and relative in directories:
                    directories.remove(relative)
                    pending.append(entry)
                    continue
                member = files.pop(relative, None)
                if member is None:
                    raise ValueError("Unexpected content in Sparkle extraction")
                with archive.open(member) as stream:
                    if not _compare(stream, member, entry):
                        raise ValueError("Sparkle extraction differs from the release ZIP")
        if files or directories:
            raise ValueError("Incomplete Sparkle extraction")
    return seen


def check_extraction(cache, update, sha256, installed, retire):
    if not re.fullmatch(r"[a-f0-9]{64}", sha256) or cache.name != "Sparkle_generate_appcast":
        raise ValueError("Unexpected Sparkle cache identifier")
    folder = cache / sha256
    if not folder.exists() and not folder.is_symlink():
        return
    if (folder.resolve(strict=True) != folder or not folder.is_dir()
            or folder in installed.resolve().parents):
        raise ValueError("Unsafe Sparkle cache path")
    seen = _inspect(folder, update)
    opened = subprocess.run(["/usr/sbin/lsof", "-nP", "-t", "+D", str(folder)],
                            capture_output=True, timeout=30)
    if opened.returncode != 1 or opened.stdout or opened.stderr:
        raise ValueError("Sparkle extraction in use or unable to verify it is closed")
    if any(_identity(entry) != identity for entry, identity in seen.items()):
        raise ValueError("Sparkle extraction changed during verification")
    print(f"Verified Sparkle extraction for {update.name}")
    if retire:
        # Never recursively delete a cache. New files are not on this list
        # and a nonempty directory cannot be removed with rmdir.
        for entry, identity in reversed(seen.items()):
            if stat.S_ISDIR(identity[2]):
                entry.rmdir()
            elif _identity(entry) == identity:
                entry.unlink()
            else:
                raise ValueError("Sparkle extraction changed before retirement")
        print(f"Retired Sparkle extraction for {update.name}")
