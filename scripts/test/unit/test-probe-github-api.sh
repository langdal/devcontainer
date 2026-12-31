#!/usr/bin/env bash
# probe_github_api (run-in-vm.sh) must pass on the first reachable probe,
# retry a bounded number of times, and on exhaustion dump diagnostics and
# fail with a single ::error:: line. ssh_in and sleep are stubbed.
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
DEV_CI_TEST_MODE=1 . "$ROOT/scripts/test/run-in-vm.sh"

fail() { echo "FAIL: $*"; exit 1; }
# The stubs run inside $(...) subshells, so count calls in a file.
T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
bump() { echo x >> "$T/$1"; }
count() { [ -f "$T/$1" ] && wc -l < "$T/$1" | tr -d ' ' || echo 0; }
reset() { rm -f "$T/ssh" "$T/sleep"; }
sleep() { bump sleep; }
export VM_PROBE_TRIES=3

# 1. Reachable on attempt 2.
reset
ssh_in() { bump ssh; [ "$(count ssh)" -ge 2 ] && { echo "HTTP 200 via 140.82.112.6"; return 0; }; echo "curl: (7) Failed to connect"; return 7; }
out="$(probe_github_api 2222 2>&1)" || fail "expected success, got: $out"
case "$out" in *"reachable from VM: HTTP 200 via 140.82.112.6"*) ;; *) fail "missing success line: $out" ;; esac
[ "$(count ssh)" -eq 2 ] || fail "expected 2 probes, got $(count ssh)"
[ "$(count sleep)" -eq 1 ] || fail "expected 1 sleep, got $(count sleep)"

# 2. Never reachable: 3 probes + 1 diagnostics call, 2 sleeps, one ::error::.
reset
ssh_in() { bump ssh; echo "curl: (7) Failed to connect"; return 7; }
if out="$(probe_github_api 2222 2>&1)"; then fail "expected failure"; fi
[ "$(count ssh)" -eq 4 ] || fail "expected 3 probes + diagnostics, got $(count ssh) calls"
[ "$(count sleep)" -eq 2 ] || fail "expected 2 sleeps, got $(count sleep)"
[ "$(printf '%s\n' "$out" | grep -c '^::error::')" -eq 1 ] || fail "expected one ::error:: line: $out"
printf '%s\n' "$out" | grep -q 'network diagnostics' || fail "no diagnostics header"

# 3. pin_vm_dns sends the public resolvers, and SKIP_TEST_DNS_OVERRIDE skips it.
reset
ssh_in() { bump ssh; printf '%s' "$2" > "$T/script"; }
pin_vm_dns 2222 >/dev/null || fail "pin_vm_dns failed"
[ "$(count ssh)" -eq 1 ] || fail "expected one ssh call"
grep -q 'nameserver 8.8.8.8' "$T/script" || fail "8.8.8.8 not pinned"
grep -q 'stop systemd-resolved' "$T/script" || fail "systemd-resolved not stopped"
reset
SKIP_TEST_DNS_OVERRIDE=1 pin_vm_dns 2222 >/dev/null || fail "skip path failed"
[ "$(count ssh)" -eq 0 ] || fail "SKIP_TEST_DNS_OVERRIDE did not skip"
echo "ok"
