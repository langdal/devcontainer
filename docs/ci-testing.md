# CI testing — local reproduction

PR CI runs lint, the unit suite and a small smoke tier of scenarios under
rootless podman (see "What runs where" below). The full suite runs nightly
in `e2e-full.yml`, which boots a fresh Debian / Ubuntu VM in QEMU per matrix
cell and runs `scripts/test/run-all.sh` inside. The same launcher also runs
on a developer laptop with the same arguments, and supports Fedora too.

## Prerequisites

### Linux
```
sudo apt install qemu-system-x86 qemu-utils cloud-image-utils \
    openssh-client rsync shellcheck
```

`/dev/kvm` must be readable+writable by your user (group `kvm` on most
distros).

### macOS
```
brew install qemu cdrtools openssh rsync shellcheck
```

KVM is unavailable; QEMU will use HVF (Apple Silicon) or fall back to
TCG (Intel without nested virt). TCG is correct but ~10× slower.

### Disk
~3 GB free for cached qcow2 images. Cache lives at
`${XDG_CACHE_HOME:-~/.cache}/devcontainer-ci/images/<distro>/`.

### RAM
The launcher allocates 4 GiB to the VM (`-m 4096`). The in-VM suite
itself runs `--dind`, which adds another ~1-2 GiB of pressure. Plan for
~6 GiB free RAM on the host, or expect the kernel to OOM-kill QEMU
mid-run. GitHub Actions `ubuntu-24.04` runners ship 16 GiB so this is
non-issue in CI.

## Running a CI cell locally

```
bash scripts/test/run-in-vm.sh fedora       # full suite in Fedora 41
bash scripts/test/run-in-vm.sh debian       # Debian 13
bash scripts/test/run-in-vm.sh ubuntu       # Ubuntu 24.04
```

### Single-command e2e

`scripts/test/run-e2e.sh` is the easy entry point: auto-installs QEMU
the first time, ensures `/dev/kvm` is writable, walks every distro
under `scripts/test/vms/`, and prints a PASS/FAIL/SKIP summary.

```
bash scripts/test/run-e2e.sh                  # all distros
bash scripts/test/run-e2e.sh fedora           # one distro
bash scripts/test/run-e2e.sh ubuntu fedora    # subset
```

### From inside `./dev up --maint`

Maintenance containers passthrough `/dev/kvm` (when present on the host)
and have sudo + no firewall, so the same command works without leaving
the sandbox:

```
./dev up --maint
# inside the container:
bash scripts/test/run-e2e.sh
```

Normal-mode and `--dind` containers don't mount `/dev/kvm` and can't run
the launcher (would fall through to TCG, ~10× slower, impractical for
the full suite).

After the run, logs land at:
- `scripts/test/last-run-<distro>.log` — full per-scenario output
- `scripts/test/last-summary-<distro>.log` — PASS/FAIL/SKIP table
- `scripts/test/serial-<distro>.log` — kernel serial console (failures only)
- `scripts/test/cloud-init-output-<distro>.log` — cloud-init log (failures only)

## What runs where

| When | Workflow / job | What |
| --- | --- | --- |
| Every PR and push to `main` (required) | `ci.yml` `lint` | `scripts/lint.sh` |
| | `ci.yml` `unit` | `scripts/test/unit/test-runner.sh` on Linux |
| | `ci.yml` `smoke` | the `smoke` tier under rootless podman, no VM |
| | `ci.yml` `macos-checks` | unit suite + `dev doctor` on a bare Mac |
| Nightly and on demand (not required) | `e2e-full.yml` `vm-matrix` | full suite, rootful, in Debian and Ubuntu VMs |
| | `e2e-full.yml` `rootless-full` | every `user` scenario under rootless podman, with the `--dind`/`--pind` host preconditions set |

Only the `ci` aggregate job is a required status check. It passes when every
other `ci.yml` job passed, so adding or removing a PR job means updating its
`needs:` list. Start `e2e-full` from the Actions tab (workflow_dispatch) when a
change touches nested engines, the image build or the uid/gid paths.

### Tiers and privilege

Scenarios declare what they need in front-matter:

```bash
# platform: linux
# privilege: user     # root = changes host state; user = needs only a runtime
# tier: smoke         # optional; smoke = also runs on every PR
```

`run-all.sh` filters on both. `DEV_TEST_PRIVILEGE=user` drops the `root`
scenarios (only `32-attack-host-mount`, which writes a sentinel into the host's
`/etc`). `DEV_TEST_TIER=smoke` runs only the `smoke` scenarios and skips
building the `:dind`/`:pind` images, which none of them need; the default,
`full`, runs everything.

```bash
sudo bash scripts/test/run-all.sh                        # rootful, all 31 scenarios
bash scripts/test/run-rootless.sh                        # rootless, the 30 user scenarios
DEV_TEST_TIER=smoke bash scripts/test/run-rootless.sh    # what PR CI runs
```

The smoke tier is the security boundary and the main start paths:
`26` allowlist approval gate, `41` a build with a uid other than 1000 (the path
that broke the build token), `47` home-volume isolation, `52` open/closed
egress, `55` `--host-port`, `56` the global mise config and `57`
`verify-firewall.sh` in both egress modes. Scenarios 30-34 (the attack
scenarios) run inside `--dind`/`--pind`, which needs the nested-engine host
setup, so they run nightly. The non-nested half of 30, sudo and `iptables -F`
refused to vscode, is checked by `verify-firewall.sh` in 57.

Host-precondition logic (runtime detection, AppArmor, SELinux, userns, subuid,
`/dev/fuse`, cgroup v2) is covered by stub-based unit tests,
`test-checks-catalog.sh` and `test-detect-runtime.sh`, not by scenarios that
flip the host's sysctls and packages. Those scenarios (01-05, 10-16) were
removed along with the cold-start timing budget (22) and the macOS stubs
(90/91).

A failing scenario prints its `[FAIL]` lines and the last 25 lines of its
output in the job log (`FAIL_TAIL_LINES` changes the count). The complete
output is in the uploaded `last-run*.log` artifact. Read it before calling a
failure flaky: the "flaky" uid/gid failures of late 2026 were a build secret
that runners with uid 1001 could not read.

`run-rootless.sh` exists because the project's own recommended Linux setup is
rootless podman, and rootful cells alone let a `docker buildx` assumption and
two rootless-hostile behaviours in the agent-inject scenario go unnoticed.

### Local runs are indicative only

A local `sudo bash scripts/test/run-all.sh` / `bash scripts/test/run-rootless.sh`
run is useful for iterating on a fix before pushing, but treat any pass/fail
tally it produces as **indicative only, not a baseline to compare against**:
it depends on host state CI doesn't share with your machine — most notably
`kernel.apparmor_restrict_unprivileged_userns` and the subuid/subgid grant,
which gate every `--dind`/`--pind` scenario and vary between hosts. Compare
the failure **set**, not just the tally, if you do compare two local runs —
a run can hit the same count with a different set. Set `GITHUB_TOKEN` before
any local run: the anonymous 60/hr GitHub API limit is shared per-IP with
everything else on the host and is usually already spent by the time a run
reaches the image-building scenarios, which fails those scenarios with no
rate-limit text in the log.

### Comparing runs

Two things will silently produce nonsense:

1. **Reading `scripts/test/last-run.log` twice.** It is shared and truncated per
   run. Capture each run to its own file, or you are comparing one run with
   itself.
2. **Running two suites concurrently.** They share one `generic-devcontainer`
   image tag, one `dev-<workspace>` container namespace and one volume
   namespace, with no isolation. Concurrent runs corrupt each other and can
   agree with each other while agreeing with nothing reproducible.

A baseline is only meaningful from a defined starting state with nothing else
touching the machine.

### macOS

There is no macOS integration cell and cannot be one on GitHub Actions: their
macOS runners are themselves VMs without nested virtualization, so
`podman machine` cannot start (confirmed 2026-08-15 — `vfkit exited
unexpectedly`). The `macos-checks` CI job therefore runs no containers. It runs
the unit suite and checks that `dev doctor` still reports on a machine where
nothing is set up. Real macOS integration coverage comes only from a manual
session on Apple Silicon.

## Debugging a single scenario

```
bash scripts/test/run-in-vm.sh fedora \
    --cmd "bash scripts/test/scenarios/57-verify-firewall.sh"
```

## Interactive shell inside a VM

```
bash scripts/test/run-in-vm.sh fedora --shell
```

Drops into an SSH session inside the booted VM after cloud-init
finishes. Exit the shell to tear down.

## Running lint

```
bash scripts/lint.sh
```

Runs shellcheck on all shell scripts, hadolint on `Dockerfile`, and
actionlint on `.github/workflows/*.yml`. Hadolint and actionlint
binaries are downloaded (sha256-pinned) to
`~/.cache/devcontainer-ci/bin/` on first run.

## Porting to a different CI

The launcher and lint script are self-contained. To run on GitLab CI,
Forgejo, drone, Buildkite, or a self-hosted runner: install the
prerequisites above, `git clone`, then call `bash scripts/lint.sh`
and `bash scripts/test/run-in-vm.sh <distro>`. The only GitHub-Actions-
specific pieces in `.github/workflows/ci.yml` are `actions/checkout`,
`actions/cache`, and `actions/upload-artifact` — all trivially
replaced.

## When the cache hurts

If a cached image becomes corrupt or the upstream image changes, edit
the corresponding `scripts/test/vms/<distro>.conf` to update
`IMAGE_SHA256` (and `IMAGE_URL` if the URL moved). The launcher detects
the new sha and re-downloads.
