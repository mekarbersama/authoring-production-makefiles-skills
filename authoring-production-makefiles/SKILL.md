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
| `make build` | Use the managed checkout’s selected HEAD, including a detached pin. Leave its revision and the service alone. Before image lookup, reject tracked edits, untracked non-ignored files, in-progress Git operations and index flags that hide changes. Perform no Git fetch or reselection. If the checkout is absent, direct the operator to `make clone`. |
| `make install [COMMIT=<full-sha>]` | Perform the same online selection as `clone` on every invocation, prepare the selected image, then register the release stopped. An unpinned install after a pin selects the current tip of the configured release branch. |
| `make clean` | Remove only the verified managed source checkout. An absent checkout is success. Keep the deployment helpers, installed release and local images available. |

Use the exact local tag `localhost/<app>:<full-sha>`. On a cache hit, print `Reused <tag>`. On a confirmed miss, build once using the selected commit’s Dockerfile, ignore rules and application context, then print `Built <tag>`. Propagate image-store lookup errors. Allowlist the build inputs, trace required assets into the final image and exclude runtime secrets. If the recipe uses submodules, materialize the recorded revisions before their first consumer, during selection when needed for an offline build. Building with the Git remote offline still requires any base images and dependency inputs the recipe consumes.

Declare action targets phony. For `make -j build install`, let `install` own image preparation and make the requested `build` depend on it with no second recipe. Standalone `build` retains its offline behavior. Hold one exclusive lock outside the managed checkout from selection through image preparation, registration verification and any recovery. Share it across Make processes for clone, build, install, clean and service mutations. Cleanup requested during registration waits for the transaction to finish.

Before using an existing checkout, verify its fixed path, Git root and directory, expected origin and local ownership marker. Reject foreign paths and symlinks. Protect local changes, in-progress Git operations, unpublished detached HEADs and diverged branches when switching. Before deleting, also check ignored and untracked files, stashes, linked worktrees, local tags, and commits reachable only from local refs or reflogs. Refresh and prune remote branch refs and verify local tags against the remote before judging publication. If the remote is offline or any work would be lost, keep the checkout and identify the blocker.

## Register the release

1. Verify local rootless Podman 5+, the user manager, a readable runtime env file and a stopped service with no pending job. Keep the env file outside both repositories with access restricted to the deployment user. For writable mounts, derive ownership from the container’s runtime identity and rootless user-namespace mapping. Verify any loaded unit’s `SourcePath` and the ownership marker on an existing base. Refuse a conflicting service, foreign base or symlinked base.
2. Stage the owned base beside its destination under `${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd/`. Use the Quadlet basename for the project’s service, an ownership marker, the exact local `Image=` tag and `Pull=never`. Back up the prior owned base. Refresh it on every install, including image cache hits. Put operator settings in the adjacent `<unit>.container.d/` directory.
3. If that directory contains a readable legacy `<app>.conf`, preserve it and skip **all four** numbered defaults. An unreadable or dangling legacy entry is an error. Otherwise seed each missing file independently. The deployment templates supply `20-environment.conf`, `20-logging.conf`, `20-publish-port.conf`, and `20-restart-policy.conf`. Publish complete files with atomic create-if-absent semantics and verify each resulting default is a readable file. Preserve existing files, including unrelated drop-ins such as `10-boot.conf`. To change the published port, edit the active mapping in its existing file. Additional `PublishPort=` entries accumulate.
4. Atomically replace the base, run `systemctl --user daemon-reload`, and verify `LoadState=loaded` and `SourcePath` equal to the installed base’s absolute path. If a legacy file appeared during seeding or reload, fail the attempt and preserve it. On success, report the service, path, selected image and stopped state.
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
| `make start` | Run only `systemctl --user start <service>`. Give a separate bounded readiness check using the project’s endpoint and expected response. |
| `make stop` / `make status` | Stop the user service or show its systemd status. |
| `make logs` | Show the service’s latest 100 user-journal entries and follow new entries until interrupted. |
| Rollback | Verify the older release supports the current schema. Run `make stop`, `make install COMMIT=<full-sha>`, then `make start` and the separate readiness check. The database keeps its current schema. |
| `make uninstall` | Require the owned registration and a stopped service. Remove the managed base and reload the user manager. Print the removed path and explicitly list retained local images, drop-in directory, env file and other operator configuration, and persistent volumes, directories or external database by actual path or resource name. |

Verify the authored targets in a disposable environment. Check that `make -n install` has no side effects, exercise the pin/offline/unpinned sequence and parallel install, and interrupt a reload with edited drop-ins present. After cleanup, inspect config with a sentinel secret in its referenced env file, exercise supported lifecycle commands, and check the running image and readiness separately. Reinstall, roll back and uninstall with a persistent test record and verify it survives. Report which checks used fixtures and which ran on a real host.
