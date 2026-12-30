#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
build_dir="$project_dir/.build"
source "$project_dir/Scripts/development_tools.zsh"
pip_version="26.2.2"
pip_tools_version="7.6.1"
tools_root="$build_dir/dependencies/requirements-tools-python-$python_version-pip-$pip_version-pip-tools-$pip_tools_version"
mode="${1:-check}"

case "$mode" in
  check | update | upgrade) ;;
  *)
    echo "Usage: $0 [check|update|upgrade]" >&2
    exit 2
    ;;
esac

python_path="${AIRCILLER_PYTHON:-}"
if [[ -n "$python_path" ]] && ! matches_version "$python_path" "Python $python_version"; then
  echo "AIRCILLER_PYTHON must point to Python $python_version." >&2
  exit 2
fi

mkdir -p "$build_dir/dependencies"
if [[ ! -e "$tools_root" && ! -L "$tools_root" ]]; then
  if [[ -z "$python_path" ]]; then
    for candidate in "${commands[python3.13]:-}" "${commands[python3]:-}" \
      /opt/homebrew/opt/python@3.13/bin/python3.13 /usr/local/opt/python@3.13/bin/python3.13; do
      if matches_version "$candidate" "Python $python_version"; then
        python_path="$candidate"
        break
      fi
    done
  fi
  if [[ -z "$python_path" && -z "${CI:-}" ]] &&
     matches_sha256 "$engine_path/airplay/python/bin/python3" "$engine_python_sha256"; then
    python_path="$engine_path/airplay/python/bin/python3"
  fi
  if [[ -z "$python_path" ]]; then
    echo "Set AIRCILLER_PYTHON to Python $python_version to create the requirements compiler." >&2
    exit 2
  fi
  staged_tools="$(mktemp -d "$build_dir/dependencies/requirements-tools.staged.XXXXXX")"
  "$python_path" -I -B -m venv --without-pip "$staged_tools"
  "$staged_tools/bin/python" -I -B "$project_dir/Scripts/build_pip.py" --install-self
  "$staged_tools/bin/python" -I -B -m pip install \
    --disable-pip-version-check \
    "pip==$pip_version" \
    "pip-tools==$pip_tools_version" \
    "build==1.6.0" \
    "click==8.5.0" \
    "packaging==26.3" \
    "pyproject-hooks==1.2.0" \
    "setuptools==84.0.0" \
    "wheel==0.48.0"
  mv "$staged_tools" "$tools_root"
fi

if ! matches_version "$tools_root/bin/python" "Python $python_version"; then
  echo "The requirements compiler needs Python $python_version. Inspect $tools_root before rebuilding it." >&2
  exit 3
fi
if [[ "$("$tools_root/bin/python" -I -B -m pip --version)" != "pip $pip_version "* ]]; then
  echo "The requirements compiler has an unexpected pip version." >&2
  exit 3
fi
if [[ "$("$tools_root/bin/python" -I -B -m piptools compile --version)" != "python -m piptools, version $pip_tools_version" ]]; then
  echo "The requirements compiler has an unexpected pip-tools version." >&2
  exit 3
fi

staged_lock="$(mktemp "$build_dir/requirements.lock.XXXXXX")"
trap 'rm -f "$staged_lock"' EXIT
cp "$project_dir/requirements.lock" "$staged_lock"

compile_arguments=(
  --generate-hashes
  --output-file="$staged_lock"
  --quiet
  --strip-extras
)
if [[ "$mode" == "upgrade" ]]; then
  compile_arguments+=(--upgrade)
fi

(
  cd "$project_dir"
  CUSTOM_COMPILE_COMMAND="./Scripts/requirements_lock.sh update" \
    "$tools_root/bin/python" -I -B -m piptools compile \
    "${compile_arguments[@]}" \
    requirements.in
)

if [[ "$mode" == "check" ]]; then
  if ! cmp -s "$project_dir/requirements.lock" "$staged_lock"; then
    echo "requirements.lock does not match requirements.in and the pinned compiler." >&2
    diff -u "$project_dir/requirements.lock" "$staged_lock" || true
    exit 4
  fi
  echo "requirements.lock is reproducible with Python $python_version, pip $pip_version, and pip-tools $pip_tools_version."
else
  mv "$staged_lock" "$project_dir/requirements.lock"
  trap - EXIT
  echo "requirements.lock updated with Python $python_version, pip $pip_version, and pip-tools $pip_tools_version."
fi
