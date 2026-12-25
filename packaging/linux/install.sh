#!/usr/bin/env bash
# Install nexus_cli from the release tarball: ./install.sh [prefix]   (default prefix: /usr/local)
set -euo pipefail

prefix="${1:-/usr/local}"
here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [ ! -f "${here}/nexus_cli" ]; then
  echo "nexus_cli binary not found next to install.sh" >&2
  exit 1
fi

install -d "${prefix}/bin"
install -m 0755 "${here}/nexus_cli" "${prefix}/bin/nexus_cli"
echo "Installed nexus_cli to ${prefix}/bin/nexus_cli"
