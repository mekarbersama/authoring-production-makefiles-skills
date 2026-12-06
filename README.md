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

Install leaves the registration stopped. A single container uses its Quadlet-generated
service as the entry unit. A group uses a native target, including when several
deployment members share one image. Startup verifies the selected release's image IDs
and effective Quadlet settings. `make probe` checks application readiness independently.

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

For a new source revision, build generation 0 uses the full SHA. The rebuild adds `-1`.
An ordinary install selects the source revision online and verifies and reuses its
latest build generation. If it was pruned, install builds the next generation. An exact install selects the specified commit and build
generation from local records, including with the Git remote offline and after `make
repo-clean`. Check schema compatibility before rolling back to an earlier release.

Run `make image-prune DRY_RUN=1` to preview unused release images and the exact
rollbacks that would become unavailable before confirming a live prune. Pruning protects
registered images and images used by existing containers. Pruned build generation
numbers remain reserved. `make repo-clean` removes the application checkout. `make
uninstall` removes the stopped registration and reports retained images, configuration
and persistent data.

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
