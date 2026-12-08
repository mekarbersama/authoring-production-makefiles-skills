---
name: authoring-production-makefiles
description: Author, review, or operate a standalone production Makefile for commit-tagged releases on rootless Podman with user systemd and Quadlet.
---

# Production deployment Makefiles

Give operators a dedicated `<app>-make` deployment repository. Its root Makefile is the
production entry point. The application checkout, such as `parcel-make/parcel/`, is
managed, disposable and Git-ignored. Commit the Makefile, helpers, registration
templates, default drop-ins, fixtures and operator README to `<app>-make`. Resolve
helper paths relative to the Makefile. Keep the Dockerfile, build-context ignore rules,
dependencies, lockfiles, assets and local development commands in the application
repository, and link its README to the deployment repository.

Derive the remote, release branch, deployment members, runtime environment, ports,
storage, application commands and readiness response from the application. Document them
in the operator README. The Linux deployment user needs GNU Make, Git and its transport
helpers, Bash, GNU coreutils, `awk`, `grep`, `sed`, `cmp`, `flock`, local rootless
Podman 5+ with Quadlet, and a running systemd user manager with `systemctl` and
`journalctl`. Include the application's probe client if needed. Run stack-specific
executables in containers.

Use singular `{object}-{verb}` targets for repository and data operations. Use
bare verbs for top-level actions and the systemd and application entry points below.
Match internal script subcommands to public target names. Remove retired targets and
compatibility aliases, including `clone`, `clean`, `check-contract` and per-command
application wrappers. Declare action targets phony and keep Make expansion free of
mutations so `make -n install` is side-effect-free.

## Select a source revision and prepare a release

| Command | Behavior |
| --- | --- |
| `make repo-clone [COMMIT=<full-sha>]` | Create the application checkout or fetch and prune published branch heads from the configured origin. A pin must be a full 40-hex commit SHA reachable from a published origin branch. Detach at the pin or select and fast-forward the configured release branch. Publish a new application checkout only after selection succeeds. |
| `make repo-clean` | Remove only the verified application checkout. An absent application checkout is success. The deployment helpers, registration and local images remain available. |
| `make build [REBUILD=1]` | Prepare a release from the selected HEAD, including a detached pin, without fetching or selecting another source revision. Before looking up images, reject tracked edits, untracked non-ignored files, in-progress Git operations and index flags that hide changes. If the application checkout is absent, direct the operator to `make repo-clone`. Prebuilding leaves the registration and runtime state unchanged. |
| `make install [COMMIT=<full-sha>] [REBUILD=1]` | Select the source revision online as in `repo-clone`, prepare the release and register it. An unpinned install after a pin selects the current tip of the configured release branch. |
| `make install COMMIT=<full-sha> GENERATION=<n>` | Verify the exact release against its local record and image IDs, then register it. Accept a non-negative build generation, including an explicit `GENERATION=0`, and require `REBUILD=0` or omission of that option. This path works offline and after `repo-clean`, without recreating the application checkout. |
| `make rebuild` | Read the installed source revision and run the equivalent of `make install COMMIT=<installed-sha> REBUILD=1`. Require an owned registration. Reject supplied `COMMIT`, `GENERATION` and `REBUILD` values, including explicit empty values. |
| `make uninstall` | Remove the stopped, owned registration. Reject `UNSAFE=1` and `RESTART=1`. |

Both install forms and `rebuild` accept `UNSAFE=0|1` and `RESTART=0|1`. Under the
deployment mutation lock, `rebuild` validates the registration inventory and reads its
source revision even if its old images are missing. Select that revision online,
recreate the application checkout if needed, verify publication on origin and materialize
submodules. Build `latest + 1` for that source revision and register the new references
and full image IDs.

Before using an existing application checkout, verify its fixed path, Git root and
directory, expected origin and local ownership marker. Reject foreign paths and
symlinks. Protect local changes, in-progress Git operations, unpublished detached HEADs
and diverged branches when switching. Before deleting, also check ignored and untracked
files, stashes, linked worktrees, local tags, and commits reachable only from local refs
or reflogs. Refresh and prune remote branch refs and verify local tags against the
remote before judging publication. If the remote is offline or any work would be lost,
keep the application checkout and identify the blocker.

Use `localhost/<app>:<tag>` for the main image and `localhost/<app>-<subsystem>:<tag>`
for additional images. A release can supply one image to several deployment members.
Build generation 0 uses the full source SHA as its tag, even with `REBUILD=1`.
Subsequent build generations append the same numeric suffix to every image, starting at
`-1`. `REBUILD=1` reruns the recipe with normal Podman caching. Ordinary build and
install reuse the latest verified build generation even if the current recipe changed.
If any image of the latest generation is missing locally, report it and build the next
generation. Preserve the prior record and reserve its number permanently.

Allowlist build inputs, trace required assets into the final images and keep runtime
secrets out of the build context. During online selection, materialize recorded
submodule revisions for offline builds. Building with the Git remote offline still
requires the recipe's base images and dependencies.

Hold the deployment mutation lock outside the application checkout through selection,
image preparation, registration verification, recovery and any requested restart.
Share it across Make processes for maintenance and lifecycle mutations. If there is a
separate application checkout lock, preserve its path and use a consistent acquisition
order. For `make -j build install`, make the requested `build` depend on `install`
without a second recipe.
A standalone build still runs offline.

Build under temporary tags and verify each image ID before publishing the complete
release. Pass the SHA-256 digest of the actual deployment build inputs as
`contract_recipe_revision` for each new build. Under the application's XDG state
directory, atomically publish an immutable generation record with the source revision,
build generation, recipe digest and ordered references and IDs. Reuse the selected
record's `contract_record_recipe` for the registration inventory. Keep older generation
records selectable when the digest is absent. Preserve that absence as an empty `#
Recipe=` header for a verified legacy record. Build a new generation to add recorded
provenance. When adopting an older single-image deployment, record the ID of its
existing bare-SHA tag once through the legacy adoption path.

Recover interrupted image publication by removing its temporary tags and verified
partial final tags. Treat other unrecorded tags as uncommitted and keep completed
generations immutable. Report an image ID mismatch and direct the operator to select
that source revision and run `make build REBUILD=1`. Propagate Podman image-store and
inspection errors. Exact selection fails on missing or mismatched images and on a
legacy `.pruned` hard-link marker. Read legacy markers in place and leave them intact.
Report `Reused <tag>` or `Built <tag>` for each image.

Manage local images directly with `podman image rm` or `podman image prune`. A stopped
registration whose containers were removed can lose its images to `podman image prune -a`.

## Choose the entry unit and verify releases before start

Use the Quadlet-generated service for an application with one registered container. For
multiple containers operated together, use a native user `<app>.target` and individual
Quadlets, including when members share an image. Temporary build, migration and admin
containers are outside the registration. Give the native target
`WantedBy=default.target` and have it pull in long-running services and timers. Use
`PartOf=` on long-running services and timers for group stop and restart. The timer
starts its one-shot service. When group shutdown must also stop an active
timer-triggered job, use `StopPropagatedFrom=<app>.target` on that service.

Write one `# Recipe=<digest>` line and one ordered `# Image=<reference> <id>` line per
release image into the installed entry definition. Use the native target definition or,
for a single container, its Quadlet definition. Use the selected release record's digest
and exact local references and full image IDs. Verify inventory syntax, the recorded
recipe digest, image order, configured image names and consistent build generation.
Before workloads start, check actual local IDs and effective Quadlet settings. Keep the
settings needed to detect drift with the registration. Fail on missing or inconsistent
inventory, drift, foreign definitions or an unfinished registration. This verification
uses the installed release and works without the application checkout or Git remote.

For a native target, require a one-shot release-check service and order workloads after
it with `Requires=` and `After=`. Ensure a later restart verifies again. For a
single-container Quadlet, use `[Service] ExecStartPre=` to run the same verification.
The hook must be able to run while a synchronous `systemctl start` holds the deployment
mutation lock. Keep this pre-start verification independent of the application readiness
probe.

## Register or unregister the release

1. Verify local rootless Podman 5+, a running user manager and no pending systemd jobs. Require stopped deployment units and containers unless `UNSAFE=1` is allowed for this operation. For install and rebuild, require the private runtime env file to be readable by the deployment user. Keep it outside both repositories with restricted access. Derive writable mount ownership from the runtime identity and rootless user-namespace mapping. Verify ownership markers and loaded unit identities before changing definitions. Refuse conflicts, foreign definitions and symlinked definitions.
2. Stage owned definitions beside their destinations under `${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd/` for Quadlets and `${XDG_CONFIG_HOME:-$HOME/.config}/systemd/user/` for native units. Include the release inventory on the entry definition and the exact local `Image=` tag and `Pull=never` on application containers. Refresh owned definitions on every install, including image cache hits. Put operator settings in the adjacent drop-in directories.
3. For a container with a readable legacy `<app>.conf`, preserve it and skip all four numbered defaults. Treat an unreadable or dangling legacy entry as an error. Otherwise seed the missing `20-environment.conf`, `20-logging.conf`, `20-publish-port.conf` and `20-restart-policy.conf` independently. Publish complete files with atomic create-if-absent semantics, verify readability and preserve operator files such as `10-boot.conf`. To change the port, edit the active mapping in its existing file. Additional `PublishPort=` values accumulate unless reset. If the legacy entry appears during publication or reload, fail and preserve it.
4. Before changing registration, durably record the transaction intent and before-images or prior absence of affected owned definitions, the managed boot link and any default drop-ins to be created. Use private persistent state and retain the staged identities and contents needed to distinguish deployment changes from operator edits. Atomically publish the registration journal and flush it and its recovery data before mutating the host. Recover pending registration under the deployment mutation lock before a new registration operation needs Git or starts changing files.
5. Publish or remove the owned definitions, validate effective Quadlet settings for registration, and reload with `systemctl --user daemon-reload`. For install and rebuild, require `LoadState=loaded`, the correct `SourcePath` for generated services and `FragmentPath` for native units, then refresh and revalidate effective settings and image IDs. For uninstall, verify the owned definitions were removed. Mark completion durably after verification. Report the entry unit, installed paths, selected images and resulting runtime state. On uninstall report removed paths and retained images, drop-ins, env files, persistent volumes, directories and external databases by actual path or resource name.
6. On registration failure or interruption, recover the prior registration or its prior absence. Preserve running deployment members during live rollback. Restore only transaction-owned changes, including any managed boot link. When undoing a seeded default, capture the directory entry before checking that its identity and contents still match what the deployment created. Preserve operator edits and replacements. Restore entries without overwriting newer files. Retain and report the journal and backups if recovery collides or fails. Reload the user manager after restoring the registration, and report a failed recovery reload with `systemctl --user daemon-reload` as the retry command.

### Opt in to live changes or restart after success

Export `UNSAFE` and `RESTART` with defaults of `0`. Require the exact values `0` or
`1`, rejecting empty and invalid values before host mutations. Both options apply to
`install`, `rebuild` and the exposed data targets `db-restore`, `db-clean`,
`storage-restore` and `storage-clean`.

- `UNSAFE=1` skips only the stopped-unit and stopped-container checks. Keep `flock`,
  pending systemd job checks, ownership and symlink checks, conflict detection,
  effective Quadlet validation, image ID verification and interactive confirmations.
- `RESTART=1` runs `systemctl --user restart <entry>` while holding the deployment
  mutation lock after the primary operation commits and its cleanup succeeds. Finish
  the registration journal and release locks needed by pre-start verification before
  invoking systemd. Wait for temporary database maintenance cleanup before restarting.
  Start the entry if it was stopped. Skip the restart on failure or cancelled
  confirmation. Propagate a failed restart and leave the committed changes in place.
- With `RESTART=0`, live install and rebuild report that running deployment members
  keep their previous observed images until `make restart`. A failure-triggered restart
  or scheduled timer can start a member on the newly registered image before that
  cutover. Check compatibility with the shared schema and runtime UID or mount
  ownership changes before registering live.

### Validate effective Quadlet settings

Use `contract_quadlet_resolve` on each installed Quadlet definition. The resolver
searches for the specific unit, matching template and truncated dash-prefix scopes, then
type-wide drop-ins like `container.d`. For the same filename, Podman 5.6+ prioritizes
scope specificity before search order. Earlier Podman 5 releases prioritize search
order first. The search visits the runtime, configuration, shared administrator and
matching administrator UID directories in that order. Podman 6+ also searches shared
distribution and matching distribution UID directories. Shared roots exclude other
UIDs' subtrees. Podman 6.2+ checks the resolved definition's directory after the normal
roots at each scope. Surviving `.conf` files apply in filename order. The resolver handles
comments and backslash continuations.
An empty assignment clears earlier values of that directive. An explicit
`[Container] Entrypoint=` is retained because it can clear the image entrypoint.

Validate the resulting values rather than checking only the template or adjacent files.
Use `contract_quadlet_require_value` for a single required value and
`contract_quadlet_reject_values` for forbidden directives. Check that application
containers use the selected registered images and `Pull=never`, and validate runtime
env, ports, resources and ownership as appropriate. Keep the snapshots used for
validation in the same shell across the reload. Use `contract_quadlet_refresh`
afterward. It compares the last surviving assignment for known scalars and ordered
surviving values for multi-value and unfamiliar directives. A comment or shadowed scalar
change can leave effective settings equivalent. A changed effective setting aborts
registration and triggers rollback while retaining operator edits. Revalidate the
refreshed values before committing.

### Upgrade or roll back

Use the current deployment account and inspect site settings before the first upgrade.
Merge active port mappings, env directives and boot policy into the adjacent operator
drop-ins before install replaces owned definitions. Keep a readable legacy `<app>.conf`
intact and reconcile overrides so each intended port is published once.

Run `make stop` and then install the desired release. Use `make config` to check the
retained site settings. For migrations, back up the database and invoke the production
migration through the application dispatcher. Then run `make start` and `make probe`
separately. To roll back, verify the older release supports the current schema and use
its exact `COMMIT` and `GENERATION`. For example, these commands prepare two build
generations for a new source revision, then register the first.

```sh
make repo-clone COMMIT=YOUR_FULL_SHA
make build
make build REBUILD=1
make stop
make install COMMIT=YOUR_FULL_SHA GENERATION=0
make start
make probe
```

## Operate the registered release

These commands run from `<app>-make`, including after `make repo-clean`.

| Command | Behavior |
| --- | --- |
| `make start`, `make stop`, `make restart`, `make status` | Invoke user systemd on the entry unit alone. Use the separate member inventory for unit-by-unit status. |
| `make daemon-reload` | Reload the deployment user's systemd manager. |
| `make enable`, `make disable` | Change boot policy idempotently while preserving runtime state. For a native target, manage the owned startup link in `default.target.wants` and preserve operator-authored links. For a generated service, manage the marked `90-production-boot.conf` Quadlet `[Install]` drop-in and reload. Preserve operator-authored files and report a conflict if a separate policy still enables the unit. On reload failure recover the previous managed policy and report the retry command. |
| `make reset-failed` | Reset failure state and start-rate counters for the entry unit and every other deployment member, including timers, timer-triggered services and release-check units. |
| `make logs` | Show the latest 100 user-journal entries across the entry unit and all other deployment members, and follow until interrupted. |
| `make probe` | Check application readiness independently of startup. Derive the endpoint from effective Quadlet settings, including the applicable port or proxy route and runtime configuration. Bound the request and verify the application's expected response. |
| `make config` | Print installed definitions and their immediate `.conf` drop-ins, including dotfiles, in deterministic order with a `# <absolute-path>` heading per file. Read the definitions and drop-ins directly and leave referenced private env files unopened, even when missing. Redact an entire inline `Environment=` assignment containing a database credential such as `DB_PASSWORD`, a credential-bearing connection URL such as `DB_URL`, or a stack-specific runtime secret. Redact all continued lines of the assignment. |
| `make members` | Print a tab-separated inventory with `UNIT`, `ACTIVE`, `ENABLEMENT`, `PODMAN RESOURCE`, `REGISTERED IMAGE` and `OBSERVED IMAGE ID`. Include stopped members and use `-` for unavailable or inapplicable fields. Resolve Podman resource names using effective Quadlet settings and user-systemd specifier expansion when needed. Inspect full image IDs for existing containers, including stopped containers. Show the registered image separately from the observed image. |

### Application and data commands

Expose exactly one dispatcher for the stack, `make artisan CMD='...'`, `make vapor
CMD='...'` or `make app CMD='...'`. Export raw `CMD` as a target-specific environment
value with `private override export CMD := $(value CMD)`. Pass it to
`contract_parse_cmd` and invoke the stack executable with the resulting argument array.
The parser supports single and double quotes and backslash escapes, passes shell and
Make expansions, substitutions, metacharacters and globs literally, and rejects unclosed
quotes and trailing backslashes.

Under the deployment mutation lock, run the command in a temporary container using the
verified registered image and production runtime configuration. Support running and
stopped registrations. Pass a TTY only when both stdin and stdout are terminals. Use the
stack's production confirmation behavior for migrations and check schema compatibility
before migrating a live release. Operators can use the same dispatcher for routes and
other admin commands.

Expose `make db-restore`, `make db-clean`, `make storage-restore` or `make
storage-clean` only for local data the deployment manages. Keep those implementations in
the consumer, scope them to the configured database or upload tree, and document the
required state, inputs and confirmation for destructive operations. Publish restored
uploads with an atomic directory swap using `mv -T`. For a live `storage-restore
UNSAFE=1 RESTART=0`, warn that active containers retain the previous bind-mounted
directories and require `make restart` to observe the restored uploads.

### Help and development

Use `make help` as the default target. List public targets and their options under
**Release**, **Service**, **Application & Data**, **Options**, and **Development**, in
that order. Put `rebuild` under **Release** and document `UNSAFE=0|1` and `RESTART=0|1`
with their defaults and scope under **Options**. Include accepted values and defaults
for `COMMIT`, `GENERATION`, `REBUILD` and `CMD`. Remove the retired `image-prune`
target and `DRY_RUN` option. Use the help module to align and wrap entries to stdout's
terminal width even if stdin is redirected. Fall back to 80 columns and use a 60-column
minimum.

## Vendor and verify the contract

Use the versioned Bash modules in `authoring-production-makefiles/contract/`. Keep
application recipes, registration journaling, templates, readiness and data operations
in the consumer.

| Module | Integration |
| --- | --- |
| `checkout.sh` | Deployment locks, application checkout identity, published revision and cleanup checks. |
| `generations.sh` | Prepare and verify images, record recipe provenance and select exact releases. |
| `systemd.sh` | Entry unit lifecycle actions, boot policy, logging and failure reset. |
| `quadlet-settings.sh` | Resolve effective Quadlet settings, assert values and detect changes across reload. |
| `members.sh` | List verified deployment members and registered and observed images. |
| `help.sh` | Detect output width and format grouped help entries. |
| `cmd.sh` | Parse raw dispatcher input into an argument array. |
| `conformance.sh` | Exercise the public Make targets in a disposable consumer fixture. |

From a canonical clone, set `revision` to an explicit full canonical Git commit SHA and
`consumer_checkout` to the deployment repository path.

```sh
bash scripts/sync-contract.sh "$revision" "$consumer_checkout"
bash scripts/sync-contract.sh --check "$revision" "$consumer_checkout"
```

Commit the resulting `scripts/production-contract/` files with `PIN` and `SHA256SUMS`. A
standalone consumer runs with its vendored copy. Wire `make test` to run `sha256sum
--check --strict SHA256SUMS` in the vendored directory first, then run public contract
conformance and all other disposable suites, including consumer unit tests. Propagate
test failures. The test target works offline and leaves real host state untouched.

Source the vendored `conformance.sh` in a Bash fixture and call `contract_conformance`
with the inputs described in that file. Use a fresh stopped deployment, a local Git
remote that can be temporarily taken offline, a published pin different from the branch
tip and an initially absent application checkout. Set `contract_fixture`,
`contract_checkout`, `contract_remote` and `contract_sha` for those paths and the pin.
Provide `contract_make` to invoke the real Make entry point. Set `contract_entry` and
list the remaining deployment members in order in `contract_members`. Pair
`contract_definitions` with `contract_image_names`, including the entry definition that
holds the image inventory. Use an empty name for definitions without an application
`Image=` directive. Use distinct image IDs for fixture rebuilds. Record host calls in an
initialized `contract_host_log` using Bash `%q` for each argument and make the journal
double return promptly. Supply read-only observations `contract_snapshot`,
`contract_boot_state`, `contract_runtime_state`, and `contract_stored_image_id REF`.
Print the same runtime state after a successful start or restart. Resolve complete
image references against the fixture image store and print their IDs. Exclude
assertion artifacts and the host log from the snapshot.

Use disposable consumer suites to cover app-specific probe and dispatcher behavior,
effective settings drift, config redaction, interrupted registration and image
publication, and persistent data retention after rollback and uninstall. If real-host
acceptance is in scope, use a disposable rootless Podman and user-systemd host to check
boot enablement, group restart, timers, observed images, application readiness and data
persistence. Report fixture and host results separately.
