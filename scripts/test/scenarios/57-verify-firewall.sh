#!/bin/bash
# scripts/test/scenarios/57-verify-firewall.sh
# platform: linux
# privilege: user
# tier: smoke
#
# Runs the in-container firewall probe, scripts/verify-firewall.sh, in both
# egress modes. It is the broadest single check of the security boundary:
# proxy up and filtering by hostname, raw-socket and direct-IPv6 bypasses
# dropped, sudo and `iptables -F` refused to vscode, and link-local/cloud
# metadata blocked. Closed mode must pass every posture check; open mode
# skips the closed-only ones (proxy, 403, raw socket, IPv6) and must still
# pass the rest -- in particular sudo, iptables and link-local, which hold
# in both modes. The nested-engine checks (8-12) skip outside --dind/--pind;
# scenarios 33/34 cover those nightly.
set -u
LIB="$(dirname "$0")/../lib"
# shellcheck source=scripts/test/lib/assert.sh
. "$LIB/assert.sh"
# shellcheck source=scripts/test/lib/restore.sh
. "$LIB/restore.sh"
require_platform linux
trap restore_host EXIT
cd "$(dirname "$0")/../../.." || exit 1
export DEV_ASSUME_YES=1
WS=$(basename "$(pwd)")
N="dev-${WS}"
remember_container "$N"
"$RUNTIME" rm -f "$N" >/dev/null 2>&1 || true

rc=0
for mode in closed open; do
    "$RUNTIME" rm -f "$N" >/dev/null 2>&1 || true
    if ! out=$(./dev exec "--$mode" -- bash scripts/verify-firewall.sh 2>&1); then
        log_fail "verify-firewall.sh failed in $mode mode:
$out"
        rc=1
        continue
    fi
    if ! expect_grep "$out" 'Results: [0-9]+ passed, 0 failed'; then
        log_fail "verify-firewall.sh in $mode mode printed no clean result line:
$out"
        rc=1
    fi
done
[ "$rc" -eq 0 ] || exit 1
log_pass "verify-firewall.sh passes in closed and open egress modes"
exit 0
