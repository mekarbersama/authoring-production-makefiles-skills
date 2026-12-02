---
name: authoring-production-makefiles
description: Use when creating, adapting, or using a Makefile to build production container images, install or uninstall releases, or inspect services.
---

# Production deployment Makefiles

Trace a release before writing recipes. Inspect image stages, ignore rules, package scripts, CI publishing steps, service definitions, and operator commands. Identify the release source, runtime services, readiness signal, and persistent paths. Reuse existing commands and naming.

Keep the production Makefile and version-controlled deployment support files in `deployment/`. Resolve support files relative to the Makefile and use the application root as the build context. From the repository root, invoke targets with `make -f deployment/Makefile.production install`.

## Common lifecycle targets

| Target | Operator contract |
| --- | --- |
| install | Prepare the selected release and install its runtime definitions. State whether this starts services, what successful installation verifies, and how to check readiness after startup. |
| uninstall | Document the required service state and verify it before removing deployment-owned artifacts. Report the configuration and persistent data retained. |

## Project-specific operations

Use the project's actual build, startup, status, log, and rollback commands. Explain what each build produces and how install selects or builds the runtime images. If the application provides a database migration target such as `migrate`, document it separately and preserve production confirmation. Distinguish reversing a database migration from restoring a retained application release. Check schema compatibility before restoring a release.

Declare action targets phony. Express ordering with prerequisite edges that also work under parallel Make. Let errors propagate. Check tools, deployment context, readable configuration, and release selection before activation. Allowlist build inputs and supply runtime secrets through the deployment platform. Trace required assets through ignore rules and final-stage copies.

Preserve persistent state across installations. Derive writable mount ownership from the runtime identity, accounting for user namespace mapping where applicable.

## Operator verification

Inspect the recipes and required configuration before using `make -f deployment/Makefile.production -n install` to review ordering. In a disposable environment, run install and verify its documented result. Start services if needed, check the running release identity, and exercise a representative request with a bounded readiness check. Repeat installation and confirm a persistent test record survives. If release rollback is supported, install a second release and verify that restoring the first works. Exercise uninstall in its required service state and confirm the documented artifacts were removed and retained data survives. Report the checks actually performed.
