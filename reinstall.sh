#!/usr/bin/env bash
#
# Reinstall the rebuilt Gwenview package from build/.
#
set -euo pipefail

SCRIPT_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

PACKAGE="$(find "${SCRIPT_DIR}/build" -maxdepth 1 -name 'gwenview_*_amd64.deb' | sort | head -n 1)"
[ -n "${PACKAGE}" ] || {
    echo "No gwenview package in build/, run ./build.sh first." >&2
    exit 1
}

sudo apt-get install -f -y --reinstall --allow-downgrades "${PACKAGE}"
