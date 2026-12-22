#!/usr/bin/env bash
# Print the single deterministic M0-F slice tarball path for this host:
# build/dist/mcp-slice-server-<SERVER_VERSION>-<os>-<arch>.tar.gz
#
# Preserved historical experiment resolver (issue #7, M0-F). The product
# distribution resolver is tools/dist_name.sh (issue #61); this one is
# only used by the `slice-dist*` Makefile targets so the M0 vertical
# slice stays reproducible with its original name and contents.
#
# Ported from devflow-spike tools/dist_name.sh @ 0b14801f — provenance in
# THIRD_PARTY.md. The version source is the slice's SERVER_VERSION
# constant (the spike read spin.toml; this repo has no manifest file).
set -euo pipefail

cd "$(dirname "$0")/.."
server=experiments/vertical-slice/mcp_slice_server.rb
version=$(sed -n 's/^SERVER_VERSION = "\(.*\)"/\1/p' "$server" | head -1)
[ -n "$version" ] || { echo "dist_name: could not read SERVER_VERSION from $server" >&2; exit 1; }
os=$(uname -s | tr '[:upper:]' '[:lower:]')
arch=$(uname -m)
echo "build/dist/mcp-slice-server-${version}-${os}-${arch}.tar.gz"
