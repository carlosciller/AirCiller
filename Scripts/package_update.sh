#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
app_path="${1:-$project_dir/.build/AirCiller.app}"
release_dir="$project_dir/.build/releases"

if [[ ! -d "$app_path" ]]; then
    echo "Build AirCiller before packaging an update." >&2
    exit 2
fi

info_plist="$app_path/Contents/Info.plist"
version="$(plutil -extract CFBundleShortVersionString raw "$info_plist")"
build="$(plutil -extract CFBundleVersion raw "$info_plist")"
feed_url="$(plutil -extract SUFeedURL raw "$info_plist")"
public_key="$(plutil -extract SUPublicEDKey raw "$info_plist")"

if [[ "$feed_url" != https://* || -z "$public_key" ]]; then
    echo "The built app does not contain a valid update feed and public key." >&2
    exit 2
fi

archive_path="$release_dir/AirCiller-$version-$build.zip"
release_notes_source="$project_dir/Distribution/ReleaseNotes/$version.md"
release_notes_path="$release_dir/AirCiller-$version-$build.md"

if [[ ! -f "$release_notes_source" ]]; then
    echo "Release notes are missing: $release_notes_source" >&2
    exit 2
fi

python3 -B "$project_dir/Scripts/release_storage.py" --preflight
codesign --verify --deep --strict "$app_path"
mkdir -p "$release_dir"
# Publish only a complete archive. A concurrent packager cannot replace it.
stage="$(mktemp -d "$release_dir/.packaging.XXXXXXXX")"
trap 'unlink "$stage/update.zip" 2>/dev/null || true; rmdir "$stage"' EXIT
ditto -c -k --sequesterRsrc --keepParent "$app_path" "$stage/update.zip"
ln "$stage/update.zip" "$archive_path"
cp "$release_notes_source" "$release_notes_path"
echo "$archive_path"
echo "$release_notes_path"
