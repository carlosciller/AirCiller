"""Check public text against local evidence. No network or readability score."""
from collections import Counter
import os
from pathlib import Path
import plistlib
import re
import sys
from urllib.parse import unquote, urlsplit


def check(root):
    errors = []
    notes = root / "Distribution/ReleaseNotes"
    entries = re.findall(r"^## (\d+\.\d+\.\d+)\b", (root / "CHANGELOG.md").read_text(), re.M)
    versions = {p.stem for p in notes.glob("[0-9]*.md")}
    for version, count in Counter(entries).items():
        if count > 1:
            errors.append(f"CHANGELOG.md: duplicate version {version}")
    for version in sorted(versions.symmetric_difference(entries)):
        errors.append(f"Missing changelog entry or release notes for {version}")
    current = plistlib.loads((root / "Info.plist").read_bytes())["CFBundleShortVersionString"]
    if current not in versions:
        errors.append(f"Missing release notes for the app version {current}")
    for version in sorted(versions):
        page = notes / (version + ".md")
        title, _, body = page.read_text().partition("\n")
        if title.strip() != f"# AirCiller {version}" or not body.strip():
            errors.append(f"{page}: check title and body")

    pages = list(root.glob("*.md"))
    for folder in ("Docs", ".github", "Distribution/ReleaseNotes"):
        pages.extend((root / folder).rglob("*.md"))
    for page in pages:
        for number, line in enumerate(page.read_text().splitlines(), 1):
            for target in re.findall(r"\]\(([^\s)]+)\)", line):
                url = urlsplit(target)
                if url.scheme or url.netloc or not url.path:
                    continue
                path = Path(os.path.normpath(page.parent / unquote(url.path)))
                if not path.is_relative_to(root) or not path.exists():
                    errors.append(f"{page}:{number}: missing local target {target}")
    return errors


if __name__ == "__main__":
    problems = check(Path(__file__).resolve().parents[1])
    if problems:
        sys.exit("\n".join(problems))
    print("Release inventory and local Markdown targets: OK")
