---
name: authoring-production-makefiles
description: Use when authoring, reviewing, or operating a standalone production Makefile for commit-tagged application releases on rootless Podman and user-systemd Quadlet.
---

# Production deployment Makefiles

Give operators one checkout, `<app>-make`, from which to run every production command as the deployment user. For example, `parcel-make/Makefile` is the entry point and `parcel-make/parcel/` is its disposable, Git-ignored application checkout.

| Repository | Files it owns |
| --- | --- |
| `<app>-make` | A plain root `Makefile`, checkout and locking helpers under `scripts/`, production helpers, base Quadlet template and default drop-ins under `deployment/`, and a README for operators. Resolve helper paths relative to the Makefile. |
| `<app>` | Dockerfile, build-context ignore rules, dependencies and lockfiles, assets and local development commands. Link its README to the deployment repository. |

Derive the application remote, release branch, service name, ports, runtime environment, migration and route commands, storage, and readiness response from the target project. Document them in the operator guide. The Linux deployment host needs GNU Make, Git and its transport helpers (including SSH when used), Bash, GNU coreutils, `grep`, `sed`, `cmp`, `flock`, local rootless Podman 5+ with Quadlet, and a running systemd user manager with `systemctl` and `journalctl`. Run additional executables such as Python inside containers.

## Source selection and image preparation

| Command | Result |
| --- | --- |
| `make clone [COMMIT=<full-sha>]` | Clone into the managed path or fetch and prune published branch heads from the configured origin. With a pin, require a full 40-hex-character commit SHA reachable from a published origin branch, then detach at it. Without a pin, select and fast-forward the configured release branch. Publish a new checkout only after selection succeeds. |
| `make build [REBUILD=1]` | Use the managed checkout’s selected HEAD, including a detached pin. Leave its revision and the service alone. Before image lookup, reject tracked edits, untracked non-ignored files, in-progress Git operations and index flags that hide changes. Perform no Git fetch or reselection. If the checkout is absent, direct the operator to `make clone`. |
| `make install [COMMIT=<full-sha>] [REBUILD=1]` | Perform the same online selection as `clone`, prepare the selected generation, then register the release stopped. An unpinned install after a pin selects the current tip of the configured release branch. |
| `make clean` | Remove only the verified managed source checkout. An absent checkout is success. Keep the deployment helpers, installed release and local images available. |

Use `localhost/<app>:<tag>` for the main image when there is one.
Name additional or subsystem images `localhost/<app>-<subsystem>:<tag>`,
such as `localhost/parcel-php:<tag>` and `localhost/parcel-caddy:<tag>`.
Several services can use the same image.

The first completed build for a commit uses the full SHA as its tag, even
with `REBUILD=1`. Each later explicit rebuild adds one shared numeric
suffix to every image for that commit, starting at `-1`. Podman accepts
the hyphen in an image tag. `REBUILD=1` reruns the recipe with normal
Podman caching. Ordinary builds and installs reuse the highest completed
generation for the selected commit, even after the build settings change.

While holding the deployment mutation lock, build under temporary tags,
verify the IDs and publish an entire generation. Store the SHA, generation
and ordered tag-to-ID mapping under the application's XDG state directory.
The atomic publication of that record commits the generation. During
recovery, remove only the interrupted publication’s temporary tags and its
verified partial final tags. Previously completed tags stay immutable.
Treat unrecorded tags as uncommitted. When adopting a single-image
deployment that predates the record, record the current ID of its existing
bare-SHA tag once. If a recorded image is missing or replaced, identify
the tag and tell the operator to run `make build REBUILD=1` with its
commit selected. Report image-store errors. Print `Reused <tag>` or
`Built <tag>` for each image.

Allowlist build inputs and trace required assets into the final image.
Keep runtime secrets out of the build context. During online selection,
materialize the recorded submodule revisions so the first build can use
them offline. Build recipes still need their base images and dependencies.

For a new Parcel commit, these commands prebuild its next generation and
install it during a planned stop. The second build prepares
`localhost/parcel:<full-sha>-1` and the install reuses that generation.

```sh
make clone COMMIT=YOUR_FULL_SHA
make build
make build REBUILD=1
make stop
make install COMMIT=YOUR_FULL_SHA
```

Declare action targets phony. For `make -j build install`, let `install` own image preparation and make the requested `build` depend on it with no second recipe. Standalone `build` retains its offline behavior. Hold the deployment mutation lock outside the managed checkout through selection, image preparation, registration verification and recovery. Use it for maintenance changes. When a separate source lock exists, preserve its path and acquire both locks in the same order whenever an operation needs both. Cleanup requested during registration waits for the transaction to finish.

Before using an existing checkout, verify its fixed path, Git root and directory, expected origin and local ownership marker. Reject foreign paths and symlinks. Protect local changes, in-progress Git operations, unpublished detached HEADs and diverged branches when switching. Before deleting, also check ignored and untracked files, stashes, linked worktrees, local tags, and commits reachable only from local refs or reflogs. Refresh and prune remote branch refs and verify local tags against the remote before judging publication. If the remote is offline or any work would be lost, keep the checkout and identify the blocker.

## Choose the application entry unit

Choose the systemd entry unit from the installed container topology. One
installed container uses its Quadlet-generated service, such as
`parcel.service`. Several installed containers operated together use a
native user `parcel.target` with their own Quadlets. A web service and
worker built from one image still use a target. Build containers and
temporary migration and admin containers do not count.

Give the native target a `WantedBy=default.target` install rule. The target
pulls in the long-running services and timers. Use `PartOf=`
on long-running services and timers to propagate group stop and restart.
A scheduler's timer triggers its one-shot service. Use
`StopPropagatedFrom=<app>.target` on that service when group shutdown must
stop a running job while leaving the timer responsible for starting it.

## Register the release

1. Verify local rootless Podman 5+, the user manager, a readable runtime env file and stopped application units with no pending jobs. Keep the env file outside both repositories with access restricted to the deployment user. For writable mounts, derive ownership from the container’s runtime identity and rootless user-namespace mapping. Verify any loaded unit’s `SourcePath` and the ownership marker on an existing base. Refuse a conflicting service, foreign base or symlinked base.
2. Stage the owned base beside its destination under `${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd/`. Use the Quadlet basename for the project’s service, an ownership marker, the exact local `Image=` tag and `Pull=never`. Back up the prior owned base. Refresh it on every install, including image cache hits. Put operator settings in the adjacent `<unit>.container.d/` directory.
3. If that directory contains a readable legacy `<app>.conf`, preserve it and skip **all four** numbered defaults. An unreadable or dangling legacy entry is an error. Otherwise seed each missing file independently. The deployment templates supply `20-environment.conf`, `20-logging.conf`, `20-publish-port.conf`, and `20-restart-policy.conf`. Publish complete files with atomic create-if-absent semantics and verify each resulting default is a readable file. Preserve existing files, including unrelated drop-ins such as `10-boot.conf`. To change the published port, edit the active mapping in its existing file. Additional `PublishPort=` entries accumulate.
4. Publish the staged definitions, run `systemctl --user daemon-reload`, and verify that every expected unit is loaded from its installed definition. Check `SourcePath` for generated services and `FragmentPath` for native units. If a legacy file appeared during seeding or reload, fail the attempt and preserve it. On success, report the service, path, selected image and stopped state.
5. On failure or interruption, restore the previous base (remove the new base on first install). If restoration fails, retain the backup and report its path. Undo only defaults created by this attempt that still have their original identity **and** contents. Capture the directory entry before checking its identity and contents, so a rename during rollback cannot discard an operator’s replacement. Restore an edited or replaced file without overwriting a newer one. Preserve and report the recovery copy if restoration collides. After restoring the base and reconciling the drop-ins, reload the user manager so it sees the recovered files. If that reload fails, report the failure and give the retry command `systemctl --user daemon-reload`.

### Upgrade an existing host

Use the existing deployment account and its user configuration. Before the first upgrade, inspect the old base for site settings. Carry them into the adjacent drop-ins before install replaces the base. For example, copy the active port mapping to `20-publish-port.conf`, the env-file directive to `20-environment.conf`, and any `[Install]` boot policy to `10-boot.conf`. Merge with existing operator edits. If the host already uses a readable legacy `<app>.conf`, retain its settings there and reconcile overrides in that file so each intended port is published once.

Run `make stop`, then `make install`. Inspect the installed files with `make config` and check the port, environment and boot directives against the prior settings. For an application with migrations, back up the database and run `make migrate`. After each step succeeds, run `make start` and check application readiness separately.

## Operate the installed release

All of these operations run from `<app>-make` after `make clean`. Resolve the installed image from the owned base. For application commands, use that local image and its production runtime configuration.

| Command | Operator-visible behavior |
| --- | --- |
| `make config` | Print the installed base, then the immediate `.conf` drop-ins (including dotfiles) in filename order. Start each file on a new line with a `# <absolute-path>` header. Read these files directly. Leave referenced env files unopened, even if missing. |
| `make migrate` (apps with migrations) | Run the project’s production migration command in a temporary container from the installed image, with the runtime env file, a TTY and interactive confirmation. Works with the service running or stopped. Back up the database and verify schema compatibility before migrating a live release. |
| `make routes` (apps with route inspection) | Run the project’s route-listing command in a temporary container from the installed image. Support a running or stopped service. |
| `make start` / `make stop` / `make restart` | Act on the application entry unit. Give a separate bounded readiness check using the project’s endpoint and expected response. |
| `make daemon-reload` | Reload the deployment user’s systemd manager. |
| `make enable` / `make disable` | Change startup policy while preserving current runtime state. For a native target, manage its `default.target` startup link and preserve other links. For a generated service, manage a marked Quadlet `[Install]` drop-in and reload the manager. Preserve operator-authored files and report a startup conflict if another file still enables the unit. If reload fails, recover the previous managed policy and report `systemctl --user daemon-reload` for retry. |
| `make reset-failed` | Reset failure state and start-rate counters for the explicit owned unit list, including timer-triggered services. |
| `make status` / `make logs` | Show status for the entry unit and its relevant members. Show their latest 100 user-journal entries and follow until interrupted. |
| Rollback | Verify the older release supports the current schema. Run `make stop`, `make install COMMIT=<full-sha>`, then `make start` and the separate readiness check. The pin selects the highest completed generation of the older commit. The database keeps its current schema. |
| `make uninstall` | Require the owned registration and a stopped service. Remove the managed base and reload the user manager. Print the removed path and explicitly list retained local images, drop-in directory, env file and other operator configuration, and persistent volumes, directories or external database by actual path or resource name. |

## Vendor and verify the contract

Use the versioned Bash helpers under `authoring-production-makefiles/contract/`.
Keep each consumer’s image recipes, source preparation, Quadlets and app
checks with the consumer. From the canonical skill repository, vendor the
same explicit revision into each consumer.

```sh
bash scripts/sync-contract.sh "$revision" "$consumer_checkout"
bash scripts/sync-contract.sh --check "$revision" "$consumer_checkout"
```

Commit the resulting `scripts/production-contract/` files with their
`PIN` and `SHA256SUMS`. Provide `make check-contract` to verify checksums
and exercise public Make targets through the consumer’s disposable fixture.
A standalone deployment checkout needs only its vendored copy.

Check dry-run install, published pins, offline prebuild, concurrent rebuilds,
and interruption during multi-image publication. Verify that prebuilding
leaves the installed generation in place and that registration recovery
preserves operator edits. After cleanup, verify maintenance, migration or
admin commands, and that `make config` leaves referenced env values unread.
On a disposable rootless Podman and user-systemd host, also check boot
enablement, group restart and timer behavior, the running image, separate
application readiness, and persistent data through rollback and uninstall.
Record the fixture and host results and any checks blocked by missing host
prerequisites.
