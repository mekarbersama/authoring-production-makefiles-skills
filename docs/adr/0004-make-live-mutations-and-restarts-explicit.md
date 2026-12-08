# Make live mutations and restarts explicit

Release registration and local data maintenance require stopped deployment members by
default. Offer `UNSAFE=1` on `install`, `rebuild` and supported data targets for operators
who accept live changes. Keep the deployment mutation lock, pending job checks,
ownership and integrity checks, and destructive clean confirmations. Uninstall always
requires a stopped deployment.

Live registration lets operators prepare the release and run a manual migration before
cutover. Running members keep their observed image, while a crash restart or scheduled
timer can start a member on the newly registered image. A live storage restore can
atomically replace an upload directory while active containers keep their original
bind mounts until restart. These workflows depend on schema and runtime identity
compatibility.

Offer `RESTART=1` on the same operations to start or restart the entry unit after the
change commits and cleanup succeeds. This works for stacks that migrate on startup,
such as TBO Client with Liquibase, and for releases that require no migration. Keep
manual migrations on the existing stack dispatcher. A `MIGRATE=1` flag or a `make
migrate` target would duplicate stack-specific migration commands and place migration
timing inside a generic deployment operation.
