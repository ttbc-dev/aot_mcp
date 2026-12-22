#!/usr/bin/env bash
# CRuby source-layout consumer check for the extracted candidate package
# (M3-C, issue #62; extracted from tools/dist_verify.sh so every check is
# deadline-bounded and runs from the extracted archive, never the
# source tree). Runs the documented entry point under the harness CRuby
# and validates the transcript with the product session oracle.
#
#   dist_cruby_source_check.sh <ruby> <extracted-top> <run-dir> <verify-session.rb>
set -euo pipefail

ruby=${1:?usage: dist_cruby_source_check.sh <ruby> <top> <run-dir> <verify-session.rb>}
top=${2:?usage: dist_cruby_source_check.sh <ruby> <top> <run-dir> <verify-session.rb>}
run_dir=${3:?usage: dist_cruby_source_check.sh <ruby> <top> <run-dir> <verify-session.rb>}
verify=${4:?usage: dist_cruby_source_check.sh <ruby> <top> <run-dir> <verify-session.rb>}

rm -rf "$run_dir"
mkdir -p "$run_dir"
rc=0
# The server's exit status is part of the contract (0 clean EOF, 1
# fatal I/O failure) — captured explicitly so set -e does not mask it.
"$ruby" "$top/examples/stdio_server.rb" \
    < "$top/examples/session.jsonl" \
    > "$run_dir/stdout.txt" 2> "$run_dir/stderr.txt" || rc=$?
if [ "$rc" -ne 0 ]; then
    echo "cruby-source: FAIL - extracted source server exited $rc" >&2
    exit "$rc"
fi
"$ruby" "$verify" --profile product "$top/examples/session.jsonl" "$run_dir/stdout.txt"
