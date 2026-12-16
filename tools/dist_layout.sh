#!/usr/bin/env bash
# Canonical dist-tarball layout resolution (PR #20 shadow-review
# hardening). A package contains exactly one top-level directory — the
# staged install tree produced by tools/package.sh. Every consumer that
# extracts a tarball resolves that directory through this resolver so a
# non-canonical tarball (multiple top-level entries, a top-level file,
# nested-only content) is a hard FAIL everywhere, not a silent
# `find | head -1` pick of whichever directory happens to sort first.
#
#   dist_resolve_top <extracted-dir> <label>
#
# Prints the top-level directory path on success; prints
# "<label>: FAIL - ..." on stderr and returns 1 otherwise.
dist_resolve_top() {
    local dir=$1 label=${2:-dist} entries
    entries=$(find "$dir" -mindepth 1 -maxdepth 1)
    if [ ! -d "$entries" ] || \
       [ "$(printf '%s\n' "$entries" | wc -l | tr -d ' ')" -ne 1 ]; then
        echo "$label: FAIL - non-canonical package layout in $dir:" >&2
        echo "$label: expected exactly one top-level directory" >&2
        printf '%s\n' "$entries" | sed "s/^/$label:   /" >&2
        return 1
    fi
    printf '%s\n' "$entries"
}
