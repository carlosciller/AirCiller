#!/bin/zsh
set -euo pipefail

project_dir="${0:A:h:h}"
source "$project_dir/Scripts/development_tools.zsh"
sparkle_sha256="52bf9e88cdd972fc0c81501377a880e90d47031bd8ca5462488f843e2609e192"
sparkle_url="https://github.com/sparkle-project/Sparkle/releases/download/$sparkle_version/Sparkle-$sparkle_version.tar.xz"
download_dir="$project_dir/.build/downloads"
dependencies_dir="$project_dir/.build/dependencies"
archive_path="$download_dir/Sparkle-$sparkle_version.tar.xz"

if validate_sparkle "$sparkle_distribution" 2>/dev/null; then
    echo "Sparkle $sparkle_version is ready."
    exit 0
fi

mkdir -p "$download_dir" "$dependencies_dir"

fetch_archive "$sparkle_url" "$archive_path" "$sparkle_sha256"

unpack_sparkle() {
  tar -xJf "$archive_path" -C "$1" || return 1
  if ! validate_sparkle "$1"; then
    echo "The Sparkle distribution is incomplete or damaged." >&2
    return 3
  fi
}

install_distribution "$sparkle_distribution" unpack_sparkle
echo "Sparkle $sparkle_version is ready."
