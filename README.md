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

## License

The written material in this repository is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0). See [LICENSE](LICENSE).
