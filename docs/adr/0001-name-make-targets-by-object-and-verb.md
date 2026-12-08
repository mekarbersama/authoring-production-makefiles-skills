# Name Make targets by object and verb

Deployment Makefiles previously mixed `{verb}-{object}` targets, bare verbs on sub-objects (`clone`, `clean`), and framework-specific per-command wrappers (`migrate`, `routes`, `smoke-send-email`, `create-client-key`, `sync-*`). Operators had to remember the word order per command and update the deployment repository whenever an application command was added.

Public Make targets follow three patterns:

- **`{object}-{verb}` with singular object prefixes** for operations scoped to a narrow sub-object. Examples include `repo-clone`, `repo-clean`, and optional data commands such as `db-restore`, `db-clean`, `storage-restore`, and `storage-clean`.
- **Bare `{verb}`** for top-level operations without a narrow sub-object. Examples include `build`, `install`, `rebuild`, `uninstall`, `probe`, `test`, and `help`.
- **`systemctl` proxies and single-word entry points**: `start`, `stop`, `restart`, `status`, `enable`, `disable`, `daemon-reload`, `reset-failed`, `logs`, `config`, `members`, plus a single application command dispatcher per stack (`artisan`, `vapor`, or `app` accepting `[CMD="..."]`).

Retired target names are removed without compatibility aliases, and internal script subcommands mirror the public target names 1:1.

## Considered Options

- **Keep `{verb}-{object}` and bare `clone`/`clean`/`check-contract` names.** Avoids breaking existing muscle memory at the cost of inconsistent prefixes and weaker tab-completion grouping.
- **Keep compatibility aliases for retired targets.** Eases transition for existing scripts at the cost of maintaining two command vocabularies in `Makefile`, `help`, tests, and operator documentation.
- **Expose curated per-command Make targets (`migrate`, `routes`, `sync-*`).** Gives individual tab-completed targets at the cost of updating the deployment repo for every new application command and duplicating argument validation.
