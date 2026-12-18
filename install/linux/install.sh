#!/usr/bin/env bash
# Install nexus_api from the release tarball: ./install.sh [prefix]   (default prefix: /usr/local)
set -euo pipefail

prefix="${1:-/usr/local}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "${here}/nexus_api" ]; then
  echo "nexus_api binary not found next to install.sh" >&2
  exit 1
fi

install -d "${prefix}/bin"
install -m 0755 "${here}/nexus_api" "${prefix}/bin/nexus_api"
echo "Installed nexus_api to ${prefix}/bin/nexus_api"
