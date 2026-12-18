#!/bin/sh
# Resolve the pinned Spinel toolchain location from
# docs/pins/toolchain.json — the AGENTS.md-designated source of truth.
# Scripts must not hardcode the versioned install path: a pin bump is a
# pins-file edit, and this resolver propagates it everywhere.
#
#   tools/spinel_pin.sh            -> $HOME/.local/spinel-<ref>/bin/spinel
#   tools/spinel_pin.sh --bin      -> same as above
#   tools/spinel_pin.sh --prefix   -> $HOME/.local/spinel-<ref>
#   tools/spinel_pin.sh --src      -> $HOME/.local/src/spinel-<ref> (build checkout)
#   tools/spinel_pin.sh --ref      -> <ref>     (e.g. master-22e95820)
#   tools/spinel_pin.sh --commit   -> <full commit SHA>
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
PINS="$ROOT/docs/pins/toolchain.json"

# Extract a scalar field from the "spinel" block without a JSON parser.
# The block runs from `"spinel": {` to `"research": {`; the top-level
# fields precede "alternatives", so the first match is the pin itself.
# tools/check.rb cross-validates this output against the parsed pins
# file — a format drift fails loudly under `make check`.
field() {
    sed -n '/"spinel": {/,/"research": {/s/^  *"'"$1"'": *"\([^"]*\)".*/\1/p' "$PINS" | head -n 1
}

ref=$(field ref)
[ -n "$ref" ] || { echo "spinel_pin: cannot read spinel.ref from $PINS" >&2; exit 1; }

case "${1:---bin}" in
    --bin)    printf '%s\n' "$HOME/.local/spinel-$ref/bin/spinel" ;;
    --prefix) printf '%s\n' "$HOME/.local/spinel-$ref" ;;
    --src)    printf '%s\n' "$HOME/.local/src/spinel-$ref" ;;
    --ref)    printf '%s\n' "$ref" ;;
    --commit)
        commit=$(field commit)
        [ -n "$commit" ] || { echo "spinel_pin: cannot read spinel.commit from $PINS" >&2; exit 1; }
        printf '%s\n' "$commit" ;;
    *) echo "usage: spinel_pin.sh [--bin|--prefix|--src|--ref|--commit]" >&2; exit 2 ;;
esac
