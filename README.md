# Authoring Production Makefiles

Use this skill to author, review or operate a dedicated `<app>-make` deployment
repository. Its root Makefile builds commit-tagged releases from a managed application
checkout and registers them with rootless Podman and user systemd Quadlet. The [skill
instructions](authoring-production-makefiles/SKILL.md) describe the full Make interface
and the [glossary](GLOSSARY.md) defines the deployment vocabulary.

## Install and operate

Give your agent the application repository, any existing deployment repository and the
release branch. Use the deployment README to prepare the host and private runtime env
file. For a Laravel deployment with a database migration, run the following as the
deployment user after backing up the database. Use `vapor` or `app` for stacks that
expose those dispatchers.

```sh
cd parcel-make
make install
make artisan CMD='migrate'
make start
make probe
make status
make members
```

By default, install requires a stopped deployment and leaves it stopped. A single
container uses its Quadlet-generated service as the entry unit. A group uses a native
target, including when several deployment members share one image. Startup verifies the
selected release's image IDs and effective Quadlet settings. `make probe` checks
application readiness independently.

`make status` reports on the entry unit. `make members` lists deployment members,
including stopped units, and displays the registered image and observed image ID side by
side. `make logs` and `make reset-failed` scope their work to all deployment members.
`make enable` and `make disable` change startup policy and preserve runtime state. `make
config` displays the installed definitions and drop-ins with inline credentials redacted
and leaves private env files unopened. Run `make help` to see the available targets and
options.

## Prepare or roll back a release

```sh
make repo-clone COMMIT=YOUR_FULL_SHA
make build
make build REBUILD=1
make stop
make install COMMIT=YOUR_FULL_SHA GENERATION=1
make start
make probe
```

For a new source revision, build generation 0 uses the full SHA. Rebuilding appends a
numeric suffix starting at `-1`. An ordinary install selects the source revision online.
Ordinary build and install reuse its latest verified build generation. If any image in
that generation is missing locally, they build the next generation and preserve the
prior record and number. An exact install selects the specified commit and build
generation from local records, including with the Git remote offline and after
`make repo-clean`. Exact selection requires every recorded image to be present and
match its recorded ID. Check schema compatibility before rolling back.

`make rebuild` takes the installed source revision from the owned registration and
runs the equivalent of `make install COMMIT=<installed-sha> REBUILD=1`. It requires an
existing registration, verifies that revision on origin, recreates the application
checkout and materializes its submodules as needed. It builds `latest + 1` for that
revision and registers the new image references and pinned IDs. Supply `UNSAFE` and
`RESTART` as needed. Any supplied `COMMIT`, `GENERATION` or `REBUILD` is rejected,
including an empty value.

Manage unused local images with `podman image rm` or `podman image prune`. A stopped
registration whose containers were removed can lose its images to `podman image prune -a`.
`make repo-clean` removes the application checkout. `make uninstall` requires a stopped
deployment and rejects `UNSAFE=1` and `RESTART=1`. It removes the registration and
reports retained images, configuration and persistent data.

## Change a live deployment or restart after a change

`make help` lists `rebuild` under **Release**. It lists `UNSAFE=0|1` and `RESTART=0|1`
under **Options**. Both default to `0` and accept only the literal values `0` and `1`.
Use them on `install`, `rebuild` and the deployment's `db-restore`, `db-clean`,
`storage-restore` and `storage-clean` targets, where available.

`UNSAFE=1` allows these operations while deployment members are running. It bypasses
only the stopped-unit and stopped-container checks. The deployment lock, pending-job
and integrity checks, and interactive clean confirmations still apply.

With `RESTART=0`, `make install UNSAFE=1` or `make rebuild UNSAFE=1` updates the
registered images while running containers keep their observed images until `make
restart`. A crash-triggered restart or scheduled timer can start a member on a newly
registered image before that cutover. Check schema compatibility, especially when
running manual migrations against the newly registered image while older containers
are active. Check runtime user IDs before installing live when the recipe changes
ownership of persistent directories.

`RESTART=1` restarts the entry unit after a successful operation and cleanup, starting
it if stopped. Failed operations and cancelled confirmations skip the restart. Use
the stack dispatcher for manual migrations as shown above. A live `storage-restore
UNSAFE=1 RESTART=0` swaps directories atomically and reports when `make restart` is
required for active containers to use the newly restored uploads.

## Vendor the contract

Set `revision` to an explicit full canonical Git commit SHA. From the canonical
repository, sync and check the consumer deployment checkout.

```sh
bash scripts/sync-contract.sh "$revision" "$consumer_checkout"
bash scripts/sync-contract.sh --check "$revision" "$consumer_checkout"
```

Commit the consumer's `scripts/production-contract/` directory, including `PIN` and
`SHA256SUMS`, and run `make test` in that checkout. It checks vendored contents first
and then runs the public Make conformance suite and the consumer's other disposable
fixtures offline.

Run the canonical repository's Bash fixture suites from its root.

```sh
set -e
for suite in tests/*.sh; do
    bash "$suite"
done
```

## License

The written material in this repository is licensed under Creative Commons Attribution
4.0 International (CC BY 4.0). See [LICENSE](LICENSE).
