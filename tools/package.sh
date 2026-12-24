#!/usr/bin/env bash
# Product distribution packaging (M3-B, issue #61), adapted from the M0-F
# machinery (issue #7, tools/package_slice.sh — provenance in
# THIRD_PARTY.md). Packages the ACTUAL M2 consumer entry point
# (examples/stdio_server.rb over the full lib/ product source) compiled
# by the pinned Spinel into the versioned candidate tarball named by
# tools/dist_name.sh. The M0 slice is never packaged as the product; its
# historical machinery is tools/package_slice.sh under the slice-dist*
# targets.
#
# Frozen contract: docs/m3-distribution-contract.md.
#
# Candidate identity and guards:
#   - one authoritative version source: RubyMCP::VERSION
#     (lib/ruby_mcp/version.rb) — the same constant the reference server
#     reports as serverInfo.version;
#   - clean tree required: a dirty git tree refuses the build (the
#     manifest's git commit must identify the packaged source); stale
#     artifacts are removed first;
#   - stale-artifact invalidation: every stale product tarball, staging
#     tree and prior binary is removed before the build — a fresh
#     artifact can never be blessed over old evidence;
#   - compiler exit 0 without output cannot pass: the binary must exist,
#     be executable, non-empty, and its file type must match the host
#     (Mach-O arm64 / ELF x86-64 — `file` output); anything else fails;
#   - safe archive members: the tar listing is gated (every member under
#     the top-level dir, no absolute paths / .. / links) BEFORE the
#     atomic rename of <tarball>.part into place;
#   - executable permissions: the staged binary is chmod 0755 before
#     archiving;
#   - manifest.json (build identity) is staged inside the package and
#     records source revision, toolchain pin/identity, compile command,
#     target ABI and the binary SHA256 — dist_verify.sh re-checks it.
#
# Toolchain-absence contract (unchanged from M0-F): without the pinned
# toolchain no fresh artifact can exist — stale artifacts are removed
# and this script reports NOT RUN with exit 0 (never a fake pass).
set -euo pipefail

cd "$(dirname "$0")/.."
source tools/dist_layout.sh

# Re-derive the identity exactly as dist_name.sh does so every guard
# below works on explicit values (never on a re-resolved name).
version=$(sed -n 's/^[[:space:]]*VERSION = "\([^"]*\)".*/\1/p' lib/ruby_mcp/version.rb | head -1)
[ -n "$version" ] || { echo "dist: FAIL - could not read RubyMCP::VERSION" >&2; exit 1; }
os=$(uname -s | tr '[:upper:]' '[:lower:]')
arch=$(uname -m)
tarball="build/dist/mcp-example-server-${version}-${os}-${arch}.tar.gz"
name="mcp-example-server-${version}-${os}-${arch}"

SPINEL_BIN=${SPINEL:-$(tools/spinel_pin.sh)}
if ! [ -x "$SPINEL_BIN" ] && ! command -v "$SPINEL_BIN" >/dev/null 2>&1; then
    # Without the toolchain no fresh artifact can exist; remove stale ones so
    # dist-* targets report NOT RUN instead of passing on old evidence. The
    # staging tree is an artifact too — it still holds the last binary.
    rm -f build/bin/mcp-example-server build/dist/mcp-example-server-*.tar.gz
    rm -rf "build/dist/$name"
    echo "dist: NOT RUN - $SPINEL_BIN absent" >&2
    exit 0
fi

# Clean-tree policy (frozen contract: "source git commit (clean tree
# required)"). A dirty tree means the recorded commit does not identify
# the packaged source — refuse and remove stale artifacts so no build
# output survives under an unidentifiable identity.
if [ -n "$(git status --porcelain)" ]; then
    rm -f build/dist/mcp-example-server-*.tar.gz
    rm -rf "build/dist/$name"
    echo "dist: FAIL - dirty git tree; the distribution contract requires a clean tree (commit must identify the packaged source)" >&2
    exit 1
fi

# Compiler identity gate: the resolved compiler must be the pinned one.
# The pins file's ref carries the short commit id (master-22e95820), and
# the pinned compiler reports it in --version output
# ("spinel unreleased (22e95820) [apple clang ...]"). An old/unpinned
# compiler (e.g. an explicit SPINEL= override) is refused here — the
# manifest can then truthfully record the pin.
spinel_commit=$(tools/spinel_pin.sh --commit)
pin_short=${spinel_commit:0:8}
spinel_version_output=$("$SPINEL_BIN" --version 2>/dev/null | head -1 || true)
case "$spinel_version_output" in
    *"$pin_short"*) ;;
    *)
        rm -f build/dist/mcp-example-server-*.tar.gz build/bin/mcp-example-server
        rm -rf "build/dist/$name"
        echo "dist: FAIL - compiler identity does not match pin $pin_short: $SPINEL_BIN reports: ${spinel_version_output:-<no --version output>}" >&2
        exit 1 ;;
esac

# Stale-artifact invalidation before any build step.
rm -f build/dist/mcp-example-server-*.tar.gz build/bin/mcp-example-server
rm -rf "build/dist/$name"

mkdir -p build/bin build/dist
# Remove any prior binary first: a compiler that exits 0 without writing
# output must not let a stale artifact be packaged as fresh.
rm -f build/bin/mcp-example-server
# Invoke via an array so a compiler path containing spaces (e.g. a
# $HOME with spaces on macOS) is never word-split; the manifest records
# the readable command line.
compile_cmd=("$SPINEL_BIN" examples/stdio_server.rb -I lib -o build/bin/mcp-example-server)
compile_cmd_display="$SPINEL_BIN examples/stdio_server.rb -I lib -o build/bin/mcp-example-server"
if ! "${compile_cmd[@]}"; then
    echo "dist: FAIL - compile failed: $compile_cmd_display" >&2
    exit 1
fi

# Compiler-exit-0-without-output guard: existence, executability, size —
# each with its own named reason (the negative controls assert on them).
bin=build/bin/mcp-example-server
if [ ! -f "$bin" ]; then
    echo "dist: FAIL - compiler exited 0 but $bin is missing" >&2
    exit 1
fi
if [ ! -s "$bin" ]; then
    echo "dist: FAIL - compiler exited 0 but $bin is empty" >&2
    exit 1
fi
if [ ! -x "$bin" ]; then
    echo "dist: FAIL - compiler exited 0 but $bin is not executable" >&2
    exit 1
fi

# Target-ABI gate: the produced binary must be for THIS host. `file`
# output is the cross-platform witness; the shared abi_gate requires
# Mach-O arm64 / ELF x86-64 exactly (a PE32+ "x86-64" string is
# refused). An unrecognizable host or mismatched format is a FAIL —
# never a silent pass.
command -v file >/dev/null 2>&1 || { echo "dist: FAIL - file(1) unavailable; cannot verify target ABI" >&2; exit 1; }
file_type=$(file -b "$bin")
if ! abi_gate "$os" "$arch" "$file_type"; then
    echo "dist: FAIL - wrong binary format for $os-$arch: $file_type" >&2
    exit 1
fi

# Stage the minimal archive: product library source, the reference
# server consumer source, the compiled binary, the authored session
# sample, install/usage note, attribution notice and the build manifest.
staging="build/dist/${name}"
mkdir -p "$staging/bin" "$staging/lib" "$staging/examples/stdio_server/tools"

cp -R lib/. "$staging/lib/"
cp examples/stdio_server.rb "$staging/examples/stdio_server.rb"
cp examples/stdio_server/tools/*.rb "$staging/examples/stdio_server/tools/"
cp examples/stdio_server/session.jsonl "$staging/examples/session.jsonl"
# Regular files only — a chmod on a directory would strip its traverse
# bit and break both the archive and later rm -rf invalidation. The
# binary is set executable after the read-only normalization.
find "$staging" -type f -exec chmod 0644 {} +
cp "$bin" "$staging/bin/mcp-example-server"
chmod 0755 "$staging/bin/mcp-example-server"

cat > "$staging/README.txt" <<EOF
mcp-example-server ${version} — ruby-mcp reference stdio server (${os}-${arch} candidate)

A fixed three-tool MCP 2025-11-25 server (echo, status, word_count)
composed on the ruby-mcp product library and compiled from
examples/stdio_server.rb with the pinned Spinel toolchain. This is a
candidate distribution artifact: not a release, not a gem, and NOT a
generic server — it serves exactly the three registered tools; it does
not discover arbitrary tools at runtime.

Layout
------
  bin/mcp-example-server          native server binary (no Ruby runtime needed)
  lib/ruby_mcp/                   product library source (one Ruby codebase)
  examples/stdio_server.rb        reference consumer entry point (same source as CRuby)
  examples/stdio_server/tools/    the three example consumer tools
  examples/session.jsonl          authored sample MCP session
  manifest.json                   build identity (source, toolchain, SHAs)
  NOTICE.txt                      attribution / license status

Native binary (no runtime installation)
---------------------------------------
  ./bin/mcp-example-server < examples/session.jsonl
  # -> initialize result, tools/list [echo status word_count], tool results

The binary speaks MCP 2025-11-25 over stdin/stdout only: no network, no
credentials, no files touched, stdout carries only MCP messages. Run it
from any working directory. System libraries only (see the per-platform
dependency inspection in docs/results/ — native compilation is NOT
static linking).

Run from source under CRuby 3.4.x / 4.0.x
-----------------------------------------
The archive carries the same documented Ruby consumer source used in
the repository. From this directory:

  ruby examples/stdio_server.rb < examples/session.jsonl

examples/stdio_server.rb resolves the bundled library through
require_relative (lib/ruby_mcp), so no gem install and no RubyGems
publication is involved. RubyMCP::VERSION (${version}, lib/ruby_mcp/version.rb)
is the single authoritative version — the tarball name and the
serverInfo.version the server reports are derived from it.

Support boundary
----------------
Synchronous single-reader/single-writer stdio server only. Request IDs
are accounted only while pending or active: a client MUST NOT reuse an
ID in a session, and the server promises no lifetime duplicate detection
or replay protection (reuse is a sender violation, not compliant
behavior and not idempotent). No HTTP, OAuth, client features,
Resources/Prompts/sampling/tasks, and no other protocol generation. Tool
access control, rate limits and result sizing are consumer
responsibilities.
EOF

cat > "$staging/NOTICE.txt" <<'EOF'
ruby-mcp example distribution — attribution and license status
==============================================================

License status: POLICY RECORDED — IMPLEMENTATION PENDING (#69); ALL RIGHTS RESERVED.
The maintainer decision for original ruby-mcp code is MIT OR Apache-2.0
(dual, copyright holder TTBC; docs/licensing.md and the M4 release
contract). LICENSE/NOTICE files and embedded provenance/notice clearance
remain #69 work; this is a candidate distribution artifact (M3/M4
preparation), no publication happens here, and redistribution beyond the
maintaining organization is not authorized while this notice stands.

Embedded components (audited in docs/embedded-component-inventory.md;
provenance per THIRD_PARTY.md / docs/licensing.md; exact build/link
evidence recorded in the M3-E results doc):

- ruby-mcp product library source (lib/ruby_mcp/**): original TTBC work,
  independent implementation of the MCP 2025-11-25 stdio server subset
  (specification pinned at docs/pins/toolchain.json; behavior re-derived
  from the specification, no spec files copied).
- examples/stdio_server.rb and examples/stdio_server/tools/: original
  example consumer code.
- Spinel runtime core (libspinel_rt.a): matz/spinel at the commit in
  manifest.json (MIT, Copyright (c) 2024- Yukihiro Matsumoto). The
  Spinel LICENSE copyright + permission notice must be included in any
  redistribution.
- mruby-derived portions inside the Spinel runtime (lib/regexp/**,
  lib/sp_bigint.c, lib/mruby_bigint.inc, lib/sp_dtoa.c,
  lib/mruby_dtoa.inc): file headers reference "See Copyright Notice in
  mruby.h", but that copyright/license text is NOT present in the pinned
  Spinel tree. Notice obligation UNRESOLVED — release blocker before
  redistribution.
- Spinel bundled json package compiled into the binary
  (packages/json/json.rb + packages/json/sp_json.o): no package-local
  LICENSE/COPYING; DESIGN.md states the API follows ruby/json 2.18.0 and
  parts are gem-derived/copied. Provenance and license UNRESOLVED —
  release blocker before redistribution.
- Spinel builtins compiled into generated C (builtins/enumerable.rb):
  covered by the Spinel LICENSE notice.

Build-only / harness material NOT embedded in or distributed with this
binary: the Spinel compiler (with libprism and RBS), the CRuby build
host, optional OpenSSL/libffi probes, and the ruby-sdk + json_schemer
verification client. The embedded-runtime license inventory remains a
release blocker for M4 publication until the unresolved items above are
resolved.
EOF

# Build manifest (the identity downstream tasks bind against). Written
# inside the package; dist_verify.sh re-derives the binary SHA256 and
# platform and refuses a mismatched artifact.
git_commit=$(git rev-parse HEAD)
spinel_ref=$(tools/spinel_pin.sh --ref)
spinel_bin_resolved=$(command -v "$SPINEL_BIN" 2>/dev/null || true)
[ -n "$spinel_bin_resolved" ] || spinel_bin_resolved=$SPINEL_BIN
spinel_bin_name=$(basename "$spinel_bin_resolved")
sha256() {
    if [ -n "${RUBY:-}" ] && "$RUBY" -rdigest -e 'puts Digest::SHA256.file(ARGV[0]).hexdigest' "$1" 2>/dev/null; then
        :
    elif command -v sha256sum >/dev/null 2>&1; then
        sha256sum "$1" | cut -d" " -f1
    else
        shasum -a 256 "$1" | cut -d" " -f1
    fi
}
spinel_bin_sha=$(sha256 "$spinel_bin_resolved")
bin_sha=$(sha256 "$bin")

# JSON-escape a shell value for the hand-assembled manifest.json: a
# compiler path or --version string containing quotes, backslashes or
# control characters must still yield parseable JSON with the exact
# recorded identity (INV-17). Backslash, double quote, tab, CR and LF
# are mapped to their JSON escapes — never silently dropped (the
# version field is already first-line by contract, so LF can only come
# from a malformed identity and is preserved as \n).
json_escape() {
    printf '%s' "$1" | awk 'BEGIN{ORS=""} {
        gsub(/\\/,"\\\\"); gsub(/"/,"\\\""); gsub(/\t/,"\\t"); gsub(/\r/,"\\r")
        if (NR > 1) printf "\\n"
        printf "%s", $0
    }'
}

# Deterministic SHA256 over the packaged Ruby source tree (lib/** +
# examples/**, sorted "sha256  path" lines) — the identity the binding
# gate checks before cruby-source executes that source (INV-16).
source_tree_sha() {
    (cd "$1" && find lib examples -type f | LC_ALL=C sort | while IFS= read -r f; do
        printf '%s  %s\n' "$(sha256 "$f")" "$f"
    done) | sha256sum 2>/dev/null | cut -d' ' -f1 || true
}
if ! command -v sha256sum >/dev/null 2>&1; then
    source_tree_sha() {
        (cd "$1" && find lib examples -type f | LC_ALL=C sort | while IFS= read -r f; do
            printf '%s  %s\n' "$(sha256 "$f")" "$f"
        done) | shasum -a 256 | cut -d' ' -f1
    }
fi
cruby_dev=$(sed -n '/"development": {/,/},/s/.*"version": "\([^"]*\)".*/\1/p' docs/pins/toolchain.json | head -1)
cruby_min=$(sed -n '/"supported_series"/,/^    ]/s/.*"latest_patch": "\([^"]*\)".*/\1/p' docs/pins/toolchain.json | head -1)
protocol_rev=$(sed -n 's/.*"protocol_revision": "\([^"]*\)".*/\1/p' docs/pins/toolchain.json | head -1)
bin_rel_display=$spinel_bin_resolved
case "$spinel_bin_resolved" in "$HOME"|"$HOME"/*) bin_rel_display="~${spinel_bin_resolved#"$HOME"}" ;; esac

source_tree_sha256=$(source_tree_sha "$staging")
# Never record an empty digest: an environment without sha256sum/shasum
# must fail the build, not emit a manifest with a blank binding.
[ -n "$source_tree_sha256" ] || {
    echo "dist: FAIL - could not compute source_tree_sha256 (sha256sum/shasum unavailable?)" >&2
    exit 1
}
{
    printf '{\n'
    printf '  "schema": "ruby-mcp-dist-manifest/1",\n'
    printf '  "kind": "build",\n'
    printf '  "recorded_at": "%s",\n' "$(json_escape "$(date -u +%Y-%m-%dT%H:%M:%SZ)")"
    printf '  "artifact": {"name": "%s", "version": "%s", "version_source": "lib/ruby_mcp/version.rb RubyMCP::VERSION"},\n' \
        "$(json_escape "$name")" "$(json_escape "$version")"
    printf '  "source": {"git_commit": "%s", "tree_clean": true, "server_source": "examples/stdio_server.rb", "library_sources": "lib/**/*.rb", "source_tree_sha256": "%s"},\n' \
        "$(json_escape "$git_commit")" "$(json_escape "$source_tree_sha256")"
    printf '  "toolchain": {"pin_ref": "%s", "pin_commit": "%s", "resolved_bin": "%s", "resolved_bin_sha256": "%s", "version_output": "%s", "compile_command": "%s"},\n' \
        "$(json_escape "$spinel_ref")" "$(json_escape "$spinel_commit")" "$(json_escape "$bin_rel_display")" "$(json_escape "$spinel_bin_sha")" "$(json_escape "$spinel_version_output")" "$(json_escape "$compile_cmd_display")"
    printf '  "target": {"os": "%s", "arch": "%s", "file_type": "%s"},\n' \
        "$(json_escape "$os")" "$(json_escape "$arch")" "$(json_escape "$file_type")"
    printf '  "pins": {"protocol_revision": "%s", "cruby_development": "%s", "cruby_minimum_series": "%s", "spinel_commit": "%s"},\n' \
        "$(json_escape "$protocol_rev")" "$(json_escape "$cruby_dev")" "$(json_escape "$cruby_min")" "$(json_escape "$spinel_commit")"
    printf '  "binary_sha256": "%s"\n' "$(json_escape "$bin_sha")"
    printf '}\n'
} > "$staging/manifest.json"

# Atomic write with a safe-member gate: a failed tar must not leave a
# fresh-mtime broken artifact that a later `make dist` reports as
# "ready", and no member may escape the top-level directory (absolute
# paths, .., or link/fifo/device entries would make the archive unsafe
# to extract).
tmp_tarball="$tarball.part"
trap 'rm -f "$tmp_tarball"' EXIT
COPYFILE_DISABLE=1 tar -czf "$tmp_tarball" -C build/dist "$name"
while IFS= read -r entry; do
    case "$entry" in
        "$name"|"$name"/*) ;;
        *) echo "dist: FAIL - unsafe archive member: $entry" >&2; exit 1 ;;
    esac
    if unsafe_member "$entry"; then
        echo "dist: FAIL - unsafe archive member: $entry" >&2
        exit 1
    fi
done < <(COPYFILE_DISABLE=1 tar -tzf "$tmp_tarball")
# The staging tree is plain files only by construction; verify it so a
# future staging regression (e.g. a copied symlink) cannot archive.
staging_stray=$(find "$staging" ! -type d ! -type f -print -quit)
if [ -n "$staging_stray" ]; then
    echo "dist: FAIL - non-plain staging entry: $staging_stray" >&2
    exit 1
fi
mv "$tmp_tarball" "$tarball"
trap - EXIT
echo "dist: $tarball"
