#!/bin/sh
# Verify-readiness gate for the dist artifact (PR #20 hardening).
# Distinguishes the three states a `dist-*` target can land in:
#
#   tarball exists                     -> exit 0  (verification proceeds)
#   tarball absent, toolchain absent   -> exit 0, prints "NOT RUN"
#     (honest absence report — the established native-probes contract)
#   tarball absent, toolchain PRESENT  -> exit 1, prints "FAIL"
#     (the build ran and produced nothing — never a silent pass)
#
# usage: dist_require.sh <tarball> <label>
tarball=${1:?usage: dist_require.sh <tarball> <label>}
label=${2:?usage: dist_require.sh <tarball> <label>}

[ -f "$tarball" ] && exit 0

PIN=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)/spinel_pin.sh
SPINEL_BIN=${SPINEL:-$("$PIN")}
if [ -x "$SPINEL_BIN" ] || command -v "$SPINEL_BIN" >/dev/null 2>&1; then
    echo "$label: FAIL - $tarball absent though the toolchain is present" >&2
    exit 1
fi
echo "$label: NOT RUN - $SPINEL_BIN absent"
exit 0
