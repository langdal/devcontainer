#!/usr/bin/env bash
# Unit: runtime selection in detect_runtime (lib/dev/runtime.sh).
#
# Replaces the old e2e scenarios 01-05, which apt-installed and removed
# docker/podman/podman-docker on the host to check which CLI `dev up
# --dry-run` picked. The same decisions are made from PATH lookups and
# `--version` alone, so stub CLIs on a sealed PATH cover them in
# milliseconds and without touching host packages:
#
#   docker only                      -> docker
#   podman only                      -> podman
#   both                             -> docker (Linux preference)
#   podman-docker shim (+ podman)    -> docker (the shim IS podman; the
#                                      engine-identity switch is covered by
#                                      test-engine-identity.sh)
#   DEV_RUNTIME=podman with both     -> podman
#   DEV_RUNTIME naming a missing CLI -> refuses with "not found on PATH"
#   neither                          -> refuses
#   macOS with docker only           -> refuses (Docker Desktop unsupported)
set -u
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../../.." && pwd)"
WORK=$(mktemp -d); trap 'rm -rf "$WORK"' EXIT
GREP=$(command -v grep)
BASH_BIN=$(command -v bash)

fail() { echo "FAIL: $1"; exit 1; }

# A sealed bin dir holding only the named stubs (plus grep, which
# _prefer_podman_cli_for_podman_engine pipes through). Nothing from the
# host's PATH is visible, so a real docker/podman cannot leak into a case.
# Stub kinds: docker = real Docker CLI on a dockerd engine; podman = podman
# CLI; shim = podman-docker's `docker` (podman under another name).
make_bin() {
    local dir="$WORK/bin-$1"; shift
    mkdir -p "$dir"; ln -sf "$GREP" "$dir/grep"
    local spec name kind ver comps
    for spec in "$@"; do
        name=${spec%%=*}; kind=${spec#*=}
        case "$kind" in
            docker) ver='Docker version 29.1.3, build 29.1.3'
                    comps='[{Engine 29.1.3 map[ApiVersion:1.52]}]' ;;
            podman|shim) ver='podman version 5.7.0'; comps='' ;;
        esac
        cat >"$dir/$name" <<EOF
#!$BASH_BIN
case "\$1" in
  --version) echo '$ver' ;;
  version)   [ -n '$comps' ] || exit 1; echo '$comps' ;;
  *)         exit 1 ;;
esac
EOF
        chmod +x "$dir/$name"
    done
    echo "$dir"
}

# Run detect_runtime in a subshell (it exits on refusal) and print
# "rc=<n> runtime=<RUNTIME>" plus anything it wrote to stderr.
pick() {
    local path=$1 os=$2 override=$3
    (
        export PATH=$path DEV_FAKE_OS=$os DEV_RUNTIME=$override
        unset DEV_FAKE_CMDS DOCKER_HOST
        # shellcheck source=lib/dev/runtime.sh
        . "$ROOT/lib/dev/runtime.sh"
        RUNTIME=""; export RUNTIME_ARGS=""
        detect_runtime 2>&1
        echo "rc=0 runtime=$RUNTIME"
    ) || echo "rc=$?"
}

expect() {  # $1=label $2=output $3=pattern (ERE)
    echo "$2" | "$GREP" -qE "$3" || fail "$1: expected /$3/, got: $2"
}

out=$(pick "$(make_bin docker-only docker=docker)" Linux "")
expect "docker-only host" "$out" 'rc=0 runtime=docker$'

out=$(pick "$(make_bin podman-only podman=podman)" Linux "")
expect "podman-only host" "$out" 'rc=0 runtime=podman$'

out=$(pick "$(make_bin both docker=docker podman=podman)" Linux "")
expect "both installed prefers docker" "$out" 'rc=0 runtime=docker$'

out=$(pick "$(make_bin shim docker=shim podman=podman)" Linux "")
expect "podman-docker shim" "$out" 'rc=0 runtime=docker$'

out=$(pick "$WORK/bin-both" Linux podman)
expect "DEV_RUNTIME=podman with both" "$out" 'rc=0 runtime=podman$'

out=$(pick "$WORK/bin-both" Linux does-not-exist)
expect "bogus DEV_RUNTIME refuses" "$out" '^rc=1$'
expect "bogus DEV_RUNTIME message" "$out" "DEV_RUNTIME=does-not-exist but 'does-not-exist' not found on PATH"

out=$(pick "$(make_bin none)" Linux "")
expect "no runtime refuses" "$out" '^rc=1$'
expect "no runtime message" "$out" 'Neither docker nor podman found'

out=$(pick "$WORK/bin-docker-only" Darwin "")
expect "macOS docker-only refuses" "$out" '^rc=1$'
expect "macOS docker-only message" "$out" 'podman is required'

out=$(pick "$WORK/bin-both" Darwin "")
expect "macOS picks podman" "$out" 'rc=0 runtime=podman$'

echo "PASS: detect_runtime picks the right CLI in all 9 host shapes"
