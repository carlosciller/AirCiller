# Sourced by the build and its local checks. Never search PATH for playback tools.
python_version="3.13.15"
engine_name="AirCillerEngine-ffmpeg-9.0.1-python-$python_version"
engine_path="$project_dir/.build/dependencies/$engine_name"
engine_python_sha256=4e1dfb03f82c5f7f253bbc3c04a79bb9f09a5cd0528829c32d6984ef309ebb2f
sparkle_version="2.9.6"
sparkle_distribution="$project_dir/.build/dependencies/Sparkle-$sparkle_version"

matches_sha256() {
  local digest
  [[ -f "$1" ]] || return 1
  digest="$(shasum -a 256 "$1")" || return 1
  [[ "${digest%% *}" == "$2" ]]
}

# The largest pinned component is below 26 MB. Never publish a partial file
# or follow a destination link, including on an interrupted retry.
fetch_archive() (
  local url="$1" destination="$2" expected="$3" partial
  if [[ -L "$destination" || ( -e "$destination" && ! -f "$destination" ) ]]; then
    echo "Expected a regular archive: $destination" >&2
    exit 3
  fi
  if matches_sha256 "$destination" "$expected"; then
    exit 0
  fi
  partial="$(mktemp "$destination.partial.XXXXXX")" || exit 1
  trap 'rm -f -- "$partial"' EXIT
  curl --fail --location --progress-bar --proto '=https' --proto-redir '=https' --tlsv1.2 \
    --connect-timeout 15 --max-time 300 --max-filesize 67108864 \
    --output "$partial" "$url" || exit $?
  if ! matches_sha256 "$partial" "$expected"; then
    echo "SHA-256 verification failed for ${destination:t}." >&2
    exit 3
  fi
  mv -f "$partial" "$destination"
)

# Prepare and validate beside the target, on the same filesystem. An
# unsuccessful rollback must leave the previous directory available.
install_distribution() (
  local destination="$1" prepare="$2" work
  if [[ -L "$destination" || ( -e "$destination" && ! -d "$destination" ) ]]; then
    echo "Expected a dependency directory: $destination" >&2
    exit 3
  fi
  work="$(mktemp -d "$destination.staging.XXXXXX")" || exit 1
  trap 'if [[ -d "$work/previous" ]]; then
          echo "Previous distribution retained at $work/previous." >&2
        else
          rm -rf -- "$work"
        fi' EXIT
  mkdir "$work/new" || exit 1
  "$prepare" "$work/new" || exit $?
  if [[ -d "$destination" ]]; then
    mv "$destination" "$work/previous" || exit 1
  fi
  if ! mv "$work/new" "$destination"; then
    if [[ -d "$work/previous" && ! -e "$destination" && ! -L "$destination" ]]; then
      mv "$work/previous" "$destination"
    fi
    exit 1
  fi
  rm -rf -- "$work/previous"
)

# Executable digests are for the unmodified members of the two pinned archives
# in bootstrap_engine.sh. Check before executing a build cache's contents.
validate_engine() {
  local root="$1" ffmpeg="$1/ffmpeg/bin" python="$1/airplay/python/bin/python3"
  [[ -x "$ffmpeg/ffmpeg" && -x "$ffmpeg/ffprobe" && -x "$python" &&
     -s "$root/ffmpeg/LICENSES/FFmpeg-LGPL-2.1.txt" ]] || return 1
  matches_sha256 "$ffmpeg/ffmpeg" 5610bbc983725ed41090fe4b9e8342f3472b61664a9f11e4d92fbfe7588c4e3c || return 1
  matches_sha256 "$ffmpeg/ffprobe" 571c2e9d1ac60f45e83b0717f1ca364229306fb18e1bcc9d67072debefad73e1 || return 1
  matches_sha256 "$python" "$engine_python_sha256" || return 1
  "$ffmpeg/ffmpeg" -version >/dev/null || return 1
  "$ffmpeg/ffprobe" -version >/dev/null || return 1
  "$python" -I -B -c 'import asyncio, ctypes, ssl'
}

require_engine() {
  if ! validate_engine "$engine_path"; then
    echo "The bundled playback engine is missing or damaged. Run ./Scripts/bootstrap_engine.sh." >&2
    return 2
  fi
}

# Pin the framework executable (including its signature) and verify its
# nested helpers and resources before the framework enters a build.
validate_sparkle() {
  local root="$1" framework="$1/Sparkle.framework" bin="$1/bin"
  [[ -s "$root/LICENSE" && -x "$framework/Sparkle" && -x "$bin/generate_keys" &&
     -x "$bin/generate_appcast" && -x "$bin/sign_update" ]] || return 1
  matches_sha256 "$bin/generate_keys" 2d18ed3a9c744e58150513d9b2e3c2eb76fd0b9621e3e4678d46dd972547e8fe || return 1
  matches_sha256 "$bin/generate_appcast" b3b54ba3fb85ef1f25eb2f5a9ad90c32ba6e71af777b181c50ffb5d860bac6b7 || return 1
  matches_sha256 "$bin/sign_update" bfb52400c3da18bb4c251ac4818c2c2e1e31c2e649a45b31c11109b6e57b34ad || return 1
  matches_sha256 "$framework/Sparkle" af5e78fd89e26dedda1bbbe96221fd7e87abdbc58b4802e470f3157d5966bc5a || return 1
  codesign --verify --deep --strict "$framework"
}

require_sparkle() {
  if ! validate_sparkle "$sparkle_distribution"; then
    echo "Sparkle is missing or damaged. Run ./Scripts/bootstrap_sparkle.sh." >&2
    return 2
  fi
}

matches_version() {
  local actual
  [[ -f "$1" && -x "$1" ]] || return 1
  actual="$("$1" --version)" || return 1
  [[ "$actual" == "$2" ]]
}

resolve_node() {
  local expected="v$(< "$project_dir/.node-version")"
  local node="${AIRCILLER_NODE:-${commands[node]:-}}"
  if matches_version "$node" "$expected"; then
    print -r -- "$node"
    return
  fi
  # Optional local copy from nodejs.org/dist/v24.19.0, Darwin arm64. Never
  # substitute a different runtime for CI or a developer's explicit override.
  if [[ -z "${CI:-}" && -z "${AIRCILLER_NODE:-}" && "$expected" == v24.19.0 ]]; then
    node="$project_dir/.build/dependencies/node-$expected-darwin-arm64/bin/node"
    if matches_sha256 "$node" 27db838bb204ef7c21df2931f5656e4c8fb32e6e947f363a402b49714d32b5b1 &&
       matches_version "$node" "$expected"; then
      print -r -- "$node"
      return
    fi
  fi
  echo "Node $expected is required for the private-control checks. Set AIRCILLER_NODE to that executable." >&2
  return 2
}
