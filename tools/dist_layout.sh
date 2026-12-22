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

# plain_entries_gate TOP-DIR [LABEL] — every extracted entry is a
# regular file or directory. A symlinked bin/mcp-slice-server would make
# a consumer exec or hash the link's HOST target instead of the shipped
# artifact, so link/fifo/device entries FAIL. dist_resolve_top's [ -d ]
# follows symlinks, so this gate must run wherever a consumer execs or
# hashes the extracted tree — not only under inspect.
plain_entries_gate() {
    local top=$1 label=${2:-dist} stray
    stray=$(find "$top" ! -type d ! -type f -print -quit)
    if [ -n "$stray" ]; then
        echo "$label: FAIL - non-plain entry in package: $stray" >&2
        return 1
    fi
}

# unsafe_member PATH — return 0 when a tar member path is unsafe:
# absolute, empty, or carrying an empty / "." / ".." component. A prefix
# match alone (`"$name/"*`) would accept `$name/lib/../../evil`, so every
# consumer that lists or extracts an archive runs this check.
unsafe_member() {
    case "$1" in
        ""|/*|//*) return 0 ;;
    esac
    local rest="$1" comp
    while [ -n "$rest" ]; do
        comp="${rest%%/*}"
        case "$comp" in
            ""|"."|"..") return 0 ;;
        esac
        case "$rest" in
            */*) rest="${rest#*/}" ;;
            *) rest="" ;;
        esac
    done
    return 1
}

# unsafe_members_gate TARBALL LABEL — read `tar -tzf` and FAIL on the
# first unsafe member. Run BEFORE any extraction so a traversal member
# cannot write outside the extract dir.
unsafe_members_gate() {
    local tarball=$1 label=${2:-dist} entry line type
    while IFS= read -r entry; do
        if unsafe_member "$entry"; then
            echo "$label: FAIL - unsafe archive member: $entry" >&2
            return 1
        fi
    done < <(tar -tzf "$tarball")
    # Member TYPES: only regular files (-) and directories (d) are
    # allowed. A symlink/hardlink/fifo/device entry could be materialized
    # during extraction before plain_entries_gate inspects the extracted
    # tree, and a link can be traversed by later members.
    while IFS= read -r line; do
        type=${line%"${line#?}"}
        case "$type" in
            -|d) ;;
            *) echo "$label: FAIL - unsafe archive member type in listing: $line" >&2
               return 1 ;;
        esac
    done < <(tar -tvzf "$tarball")
    return 0
}

# abi_gate OS ARCH FILE_TYPE — the host-ABI gate shared by package.sh
# and the inspect self-test. FILE_TYPE is `file -b` output. Only the
# exact host format/arch pairs are accepted: Mach-O arm64 on darwin-arm64,
# ELF x86-64 on linux-x86_64 (a PE32+ "x86-64" string is NOT ELF and is
# refused). Any other host/format is a FAIL — never a silent pass.
abi_gate() {
    local os=$1 arch=$2 file_type=$3
    case "$os-$arch" in
        darwin-arm64)
            printf '%s' "$file_type" | grep -q "Mach-O" &&
                printf '%s' "$file_type" | grep -qw "arm64" ;;
        linux-x86_64)
            printf '%s' "$file_type" | grep -q "ELF" &&
                printf '%s' "$file_type" | grep -qw "x86-64" ;;
        *)
            return 1 ;;
    esac
}
