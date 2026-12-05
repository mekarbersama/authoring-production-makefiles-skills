# Authoring Production Makefiles

This skill helps a coding agent create, review and operate a dedicated `<app>-make` deployment repository. Its root Makefile builds commit-tagged images from application source and registers releases with rootless Podman and systemd user Quadlet.

## Usage

Give your agent the application repository, the deployment repository if one exists, and the release branch. For a first install, follow the deployment repository’s README to prepare the host and runtime env file. For an application named `parcel` with database migrations, run these commands as the deployment user.

```sh
cd parcel-make
make install
make migrate
make start
make status
```

`make install` registers the release and leaves the service stopped. For applications with migrations, confirm the migration before starting. After startup, check the application’s readiness endpoint separately. The [skill instructions](authoring-production-makefiles/SKILL.md) cover configuration, readiness, rollback, source cleanup and removal.

## Prebuild and install another generation

```sh
make clone COMMIT=YOUR_FULL_SHA
make build
make build REBUILD=1
make stop
make install COMMIT=YOUR_FULL_SHA
```

For a newly built commit, the first build uses its full SHA and the rebuild
adds `-1`. Install selects the highest completed generation. Prebuild uses
the selected checkout with the Git remote offline. One installed container
uses its generated service. A group of containers uses a native target,
including when several members share one image.

`make enable` and `make disable` set startup policy. `make restart` operates
the entry unit, `make daemon-reload` reloads user systemd, and
`make reset-failed` scopes the reset to the application units.

## Vendor the contract

Choose an explicit canonical commit. From this repository, sync and check a
consumer deployment checkout.

```sh
bash scripts/sync-contract.sh "$revision" "$consumer_checkout"
bash scripts/sync-contract.sh --check "$revision" "$consumer_checkout"
```

Commit the consumer’s `scripts/production-contract/` directory and run
`make check-contract` in that checkout. It verifies the checksums and
exercises the public targets through disposable fixtures.

## License

The written material in this repository is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0). See [LICENSE](LICENSE).
