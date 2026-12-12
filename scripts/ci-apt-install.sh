#!/usr/bin/env bash
# CI helper: `apt-get update` + `apt-get install` with retries.
#
# Usage: bash scripts/ci-apt-install.sh <package>...
#
# Retrying the pair, not just `update`, is the point. On GitHub's
# ubuntu-24.04 runners the Ubuntu archive mirror is occasionally unreachable,
# and `apt-get update` still exits 0: it just drops that source and refreshes
# the others (packages.microsoft.com). The failure only shows up at install
# time as "Unable to locate package". So a failed install triggers a fresh
# update, and Acquire::Retries covers transient fetch errors within each try.
set -euo pipefail

[ "$#" -gt 0 ] || { echo "usage: $0 <package>..." >&2; exit 2; }

attempts=4
apt_opts=(-o Acquire::Retries=3)

for i in $(seq 1 "$attempts"); do
  if sudo apt-get "${apt_opts[@]}" update &&
     sudo apt-get "${apt_opts[@]}" install -y --no-install-recommends "$@"; then
    exit 0
  fi
  if [ "$i" -lt "$attempts" ]; then
    delay=$((i * 15))
    echo "::warning::apt install failed (attempt $i/$attempts); retrying in ${delay}s"
    sleep "$delay"
  fi
done

echo "::error::apt install of '$*' failed after $attempts attempts"
exit 1
