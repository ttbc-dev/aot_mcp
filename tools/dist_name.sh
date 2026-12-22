#!/usr/bin/env bash
# Print the single deterministic product dist tarball path for this host
# (M3-B, issue #61; frozen contract docs/m3-distribution-contract.md):
#
#   build/dist/mcp-example-server-<version>-<os>-<arch>.tar.gz
#
# Shared by package.sh, the Makefile dist-* targets, and CI so there is
# never a glob/head -1 artifact pick. The one authoritative version
# source is RubyMCP::VERSION in lib/ruby_mcp/version.rb — the same
# constant the reference server reports as serverInfo.version.
# tools/check.rb cross-validates this resolver against RubyMCP::VERSION.
set -euo pipefail

cd "$(dirname "$0")/.."
version_file=lib/ruby_mcp/version.rb
version=$(sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' "$version_file" | head -1)
[ -n "$version" ] || {
    echo "dist_name: could not read RubyMCP::VERSION from $version_file" >&2
    exit 1
}
os=$(uname -s | tr '[:upper:]' '[:lower:]')
arch=$(uname -m)
echo "build/dist/mcp-example-server-${version}-${os}-${arch}.tar.gz"
