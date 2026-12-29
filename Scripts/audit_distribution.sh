#!/bin/zsh
set -u

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 /path/to/AirCiller.app" >&2
  exit 2
fi

app_path="${1:A}"
if [[ ! -d "$app_path" ]]; then
  echo "App not found: $app_path" >&2
  exit 2
fi

failures=0

if codesign --verify --deep --strict "$app_path" 2>/dev/null; then
  echo "Code signature structure: valid"
else
  echo "Code signature structure: failed"
  failures=$((failures + 1))
fi

signature_details="$(codesign -d --verbose=4 "$app_path" 2>&1)" || signature_details=""
# Verify Apple's certificate chain and Developer ID Application extension.
# A local development certificate also produces a non-ad-hoc signature.
if codesign --verify --strict \
  -R='anchor apple generic and certificate leaf[field.1.2.840.113635.100.6.1.13] exists' \
  "$app_path" 2>/dev/null; then
  echo "Developer ID signature: present"
else
  echo "Developer ID signature: missing or invalid"
  failures=$((failures + 1))
fi

if print -r -- "$signature_details" | grep -Eq '^CodeDirectory .*flags=0x[[:xdigit:]]+\(([^)]*,)?runtime(,|\))'; then
  echo "Hardened Runtime: enabled"
else
  echo "Hardened Runtime: missing"
  failures=$((failures + 1))
fi

if xcrun stapler validate "$app_path" >/dev/null 2>&1; then
  echo "Notarization ticket: valid"
else
  echo "Notarization ticket: missing or invalid"
  failures=$((failures + 1))
fi

if spctl --assess --type execute "$app_path" >/dev/null 2>&1; then
  echo "Gatekeeper assessment: accepted"
else
  echo "Gatekeeper assessment: rejected"
  failures=$((failures + 1))
fi

resources="$app_path/Contents/Resources"
runtime_marker="$resources/VendorPython/.airciller-python-executable"
runtime="Engine/airplay/python/bin/python3"

bundled_tool() {
  local tool="$resources/$1"
  # Python's python3 -> python3.13 is expected. No tool may resolve outside
  # its own binary directory, including via a symlinked parent.
  [[ -f "$tool" && -x "$tool" && "${tool:A:h}" == "${tool:h}" ]]
}

if [[ ! -f "$runtime_marker" ]]; then
  echo "Python runtime marker: missing"
  failures=$((failures + 1))
elif [[ "${runtime_marker:A}" != "$runtime_marker" || "$(cat "$runtime_marker")" != "$runtime" ]] ||
     ! bundled_tool "$runtime"; then
  echo "Python runtime: invalid or outside the bundled engine"
  failures=$((failures + 1))
else
  echo "Python runtime: bundled"
fi

if bundled_tool "Engine/ffmpeg/bin/ffmpeg" && bundled_tool "Engine/ffmpeg/bin/ffprobe"; then
  echo "FFmpeg tools: bundled"
else
  echo "FFmpeg tools: missing or outside the bundled engine"
  failures=$((failures + 1))
fi

if (( failures > 0 )); then
  echo "Distribution audit: $failures issue(s)"
  exit 1
fi

echo "Distribution audit: ready"
