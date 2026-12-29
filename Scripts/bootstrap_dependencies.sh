#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
source "$project_dir/Scripts/development_tools.zsh"
target="$project_dir/VendorPython"

if [[ -n "${AIRCILLER_PYTHON:-}" ]]; then
  python_path="$AIRCILLER_PYTHON"
elif [[ -x /opt/homebrew/opt/python@3.13/bin/python3.13 ]]; then
  python_path="/opt/homebrew/opt/python@3.13/bin/python3.13"
elif [[ -x /opt/homebrew/bin/python3.13 ]]; then
  python_path="/opt/homebrew/bin/python3.13"
elif [[ -x /opt/homebrew/bin/python3 ]]; then
  python_path="/opt/homebrew/bin/python3"
elif [[ -x /usr/local/opt/python@3.13/bin/python3.13 ]]; then
  python_path="/usr/local/opt/python@3.13/bin/python3.13"
elif [[ -x /usr/local/bin/python3.13 ]]; then
  python_path="/usr/local/bin/python3.13"
elif [[ -x /usr/local/bin/python3 ]]; then
  python_path="/usr/local/bin/python3"
else
  echo "AirCiller requires Python 3.13. Install python@3.13 with Homebrew or set AIRCILLER_PYTHON." >&2
  exit 2
fi

if [[ ! -x "$python_path" ]]; then
  echo "The selected interpreter does not exist or is not executable: $python_path" >&2
  exit 2
fi

if ! "$python_path" -I -B -c 'import sys; raise SystemExit(0 if sys.version_info[:2] == (3, 13) else 1)'; then
  echo "AirCiller requires Python 3.13: $($python_path --version 2>&1)" >&2
  exit 2
fi

prepare_vendor() {
  local staged="$1"
  "$python_path" -I -B "$project_dir/Scripts/build_pip.py" install \
    --disable-pip-version-check \
    --require-hashes \
    --no-compile \
    --no-warn-script-location \
    --requirement "$project_dir/requirements.lock" \
    --target "$staged" || return $?

  rm -rf -- "$staged/bin" || return $?
  find "$staged" -type d -name __pycache__ -prune -exec rm -rf {} + || return $?
  "$python_path" -I -B "$project_dir/Scripts/check_vendor.py" "$staged" || return $?
  printf '%s\n' "Engine/airplay/python/bin/python3" > "$staged/.airciller-python-executable"
}

install_distribution "$target" prepare_vendor
echo "AirPlay engine prepared with $($python_path --version 2>&1): $target"
