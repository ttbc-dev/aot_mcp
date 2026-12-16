#!/bin/sh
# Resolve the pinned ruby-sdk fields from docs/pins/toolchain.json — the
# AGENTS.md-designated source of truth — so CI never hardcodes a commit
# that a pins bump would silently diverge from.
#
#   tools/sdk_pin.sh                -> <full commit SHA>
#   tools/sdk_pin.sh --commit       -> same as above
#   tools/sdk_pin.sh --gem-name     -> harness gem name (e.g. json_schemer)
#   tools/sdk_pin.sh --gem-version  -> pinned harness gem version
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PINS="$ROOT/docs/pins/toolchain.json"

# Scalar field inside the "research" > "ruby_sdk" block — scoped between
# `"ruby_sdk": {` and the next sibling key `"specification"`, the same
# technique spinel_pin.sh uses for the spinel block. tools/check.rb
# cross-validates this output against the parsed pins file.
field() {
    sed -n '/"ruby_sdk": {/,/"specification": {/s/^  *"'"$1"'": *"\([^"]*\)".*/\1/p' "$PINS" | head -n 1
}

case "${1:---commit}" in
    --commit)      f=commit ;;
    --gem-name)    f=harness_gem_name ;;
    --gem-version) f=harness_gem_version ;;
    *) echo "usage: sdk_pin.sh [--commit|--gem-name|--gem-version]" >&2; exit 2 ;;
esac

value=$(field "$f")
[ -n "$value" ] || { echo "sdk_pin: cannot read research.ruby_sdk.$f from $PINS" >&2; exit 1; }
printf '%s\n' "$value"
