# scripts/test/lib/restore.sh
# shellcheck shell=bash
#
# Cleanup primitives. Scenarios register the containers and named volumes
# they create, then `trap restore_host EXIT` so a failing scenario does not
# leak them into the next one.
#
# Host-state snapshots (sysctls, file modes, PATH overlays, apt packages)
# lived here too, for the host-precondition scenarios (01-05, 10-16) that
# flipped them. Those scenarios were replaced by stub-based unit tests
# (test-checks-catalog.sh, test-detect-runtime.sh), and no remaining
# scenario changes host state outside the container runtime.

declare -a _RESTORE_VOLUMES=()           # named volumes to remove
declare -a _RESTORE_CONTAINERS=()        # containers to force-remove

remember_volume() {
    _RESTORE_VOLUMES+=("$1")
}

remember_container() {
    _RESTORE_CONTAINERS+=("$1")
}

restore_host() {
    set +e
    for c in "${_RESTORE_CONTAINERS[@]:-}"; do
        [ -z "$c" ] && continue
        ${RUNTIME:-docker} rm -f "$c" >/dev/null 2>&1
    done

    for v in "${_RESTORE_VOLUMES[@]:-}"; do
        [ -z "$v" ] && continue
        ${RUNTIME:-docker} volume rm "$v" >/dev/null 2>&1
    done
    return 0
}
