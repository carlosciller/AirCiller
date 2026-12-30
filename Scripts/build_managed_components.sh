#!/bin/zsh
set -uo pipefail
# Let failed nested commands unwind to the top-level EXIT cleanup. With
# ERR_EXIT, zsh can exit directly from a function and strand both directories.
setopt ERR_RETURN

project_dir="${0:A:h:h}"
source "$project_dir/Scripts/development_tools.zsh"
build_root="$project_dir/.build/managed-components"
downloads="$build_root/downloads"
output="$build_root/output"

ffmpeg_version="9.0.1"
ffmpeg_sha256="cf38e0e28c7e5605942c4a77755349b0145804a397af37eb1fb4c77cb237f635"
ffmpeg_url="https://ffmpeg.org/releases/ffmpeg-$ffmpeg_version.tar.xz"

python_release="20260807"
python_archive="cpython-$python_version+$python_release-aarch64-apple-darwin-install_only_stripped.tar.gz"
python_sha256="dbadb0ffe46f8bace50daaf8a0c5fc6903c003690776da9eb5269e33c856bb53"
python_url="https://github.com/astral-sh/python-build-standalone/releases/download/$python_release/${python_archive/+/%2B}"

for directory in "$build_root" "$downloads" "$output"; do
  if [[ -L "$directory" ]]; then
    echo "Refusing a linked build directory: $directory" >&2
    exit 3
  fi
  mkdir -p "$directory"
done
staging="$(mktemp -d "$build_root/build.staging.XXXXXX")"
ffmpeg_prefix=""
trap 'rm -rf -- "$staging"
      if [[ -n "$ffmpeg_prefix" ]]; then rm -rf -- "$ffmpeg_prefix"; fi' EXIT

package_zip() {
  local package="$1" destination="$2" candidate="$staging/${2:t}"
  if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
    echo "Expected a regular package: $destination" >&2
    return 3
  fi
  ditto -c -k --keepParent --norsrc --noextattr --noqtn --noacl "$package" "$candidate"
  unzip -tq "$candidate"
  mv -f "$candidate" "$destination"
  shasum -a 256 "$destination"
}

build_ffmpeg() {
  local archive="$downloads/ffmpeg-$ffmpeg_version.tar.xz"
  local source="$staging/ffmpeg-$ffmpeg_version"
  local package="$staging/ffmpeg"
  local zip_path="$output/ffmpeg-$ffmpeg_version-macos-arm64.zip"

  fetch_archive "$ffmpeg_url" "$archive" "$ffmpeg_sha256"
  tar -xJf "$archive" -C "$staging"
  # Keep FFmpeg's configure prefix free of spaces even in a checkout with spaces.
  ffmpeg_prefix="$(mktemp -d /tmp/AirCiller-FFmpeg.XXXXXX)"
  mkdir -p "$package/bin" "$package/LICENSES"

  (
    cd "$source"
    ./configure \
      --prefix="$ffmpeg_prefix" \
      --arch=arm64 \
      --target-os=darwin \
      --disable-shared \
      --enable-static \
      --disable-autodetect \
      --enable-zlib \
      --enable-iconv \
      --extra-ldflags=-liconv \
      --enable-pthreads \
      --disable-doc \
      --disable-debug \
      --disable-avdevice \
      --disable-ffplay
    make -j"$(sysctl -n hw.logicalcpu)"
    make install
  )

  cp "$ffmpeg_prefix/bin/ffmpeg" "$ffmpeg_prefix/bin/ffprobe" "$package/bin/"
  strip -x "$package/bin/ffmpeg" "$package/bin/ffprobe"
  cp "$source/COPYING.LGPLv2.1" "$package/LICENSES/FFmpeg-LGPL-2.1.txt"
  printf '%s\n' "$ffmpeg_version" > "$package/VERSION"
  package_zip "$package" "$zip_path"
}

build_python() {
  local archive="$downloads/$python_archive"
  local package="$staging/airplay"
  local zip_path="$output/airplay-python-$python_version-macos-arm64.zip"

  fetch_archive "$python_url" "$archive" "$python_sha256"
  mkdir -p "$package"
  tar -xzf "$archive" -C "$package"
  "$package/python/bin/python3" -I -B -c 'import ssl, sqlite3, zlib'
  printf '%s\n' "$python_version" > "$package/VERSION"
  package_zip "$package" "$zip_path"
}

case "${1:-all}" in
  ffmpeg) build_ffmpeg ;;
  airplay) build_python ;;
  all)
    build_ffmpeg
    build_python
    ;;
  *)
    echo "Usage: $0 [ffmpeg|airplay|all]" >&2
    exit 2
    ;;
esac
