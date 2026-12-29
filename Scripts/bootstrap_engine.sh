#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
source "$project_dir/Scripts/development_tools.zsh"
dependencies_dir="$project_dir/.build/dependencies"
downloads_dir="$dependencies_dir/downloads"

release_base="https://github.com/carlosciller/AirCiller/releases/download/v0.10.3"
ffmpeg_archive="ffmpeg-9.0.1-macos-arm64.zip"
ffmpeg_sha256="059a683433d3b05f7fe1f2231942cebeb51bbbded3cbed46da1d702f3a451c83"
airplay_archive="airplay-python-3.13.15-macos-arm64.zip"
airplay_sha256="4481b749d5a147f1762026940387ed4476d71d98edf781532a8d0949ea883221"

if validate_engine "$engine_path" 2>/dev/null; then
  echo "$engine_path"
  exit 0
fi

mkdir -p "$dependencies_dir" "$downloads_dir"
fetch_archive "$release_base/$ffmpeg_archive" "$downloads_dir/$ffmpeg_archive" "$ffmpeg_sha256"
fetch_archive "$release_base/$airplay_archive" "$downloads_dir/$airplay_archive" "$airplay_sha256"

unpack_engine() {
  ditto -x -k --norsrc --noextattr --noqtn --noacl "$downloads_dir/$ffmpeg_archive" "$1" || return 1
  ditto -x -k --norsrc --noextattr --noqtn --noacl "$downloads_dir/$airplay_archive" "$1" || return 1
  if ! validate_engine "$1"; then
    echo "The bundled playback engine did not pass validation." >&2
    return 3
  fi
}

install_distribution "$engine_path" unpack_engine
echo "$engine_path"
