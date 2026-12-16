#!/usr/bin/env bash
# scripts/test/unit/test-runner.sh — walks test-*.sh, prints summary.
#
# Exit 77 from a test is "skipped", not "passed": a few tests drive `dev`
# end to end and genuinely cannot run without a container runtime (the
# macOS CI cell has none, by design). Counting skips separately keeps that
# visible instead of laundering it into a pass. Any other non-zero exit is a
# failure, and fails the run.
set -u
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT=$(mktemp); trap 'rm -f "$OUT"' EXIT
PASS=0; FAIL=0; SKIP=0; FAILED=()
for t in "$DIR"/test-*.sh; do
    [ "$(basename "$t")" = "test-runner.sh" ] && continue
    name=$(basename "$t" .sh)
    rc=0; bash "$t" >"$OUT" 2>&1 || rc=$?
    case "$rc" in
        0)  echo "PASS $name"; PASS=$((PASS+1)) ;;
        77) echo "SKIP $name (needs a container runtime)"; SKIP=$((SKIP+1)) ;;
        *)  echo "FAIL $name"
            sed 's/^/  /' "$OUT"
            FAILED+=("$name")
            FAIL=$((FAIL+1)) ;;
    esac
done
echo
echo "Unit summary: $PASS passed, $FAIL failed, $SKIP skipped"
[ "$FAIL" -eq 0 ]
