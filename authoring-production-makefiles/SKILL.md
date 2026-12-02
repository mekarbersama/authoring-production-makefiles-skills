---
name: authoring-production-makefiles
description: Use when creating, adapting, or using a Makefile to build production container images, install or uninstall releases, or inspect services.
---

# Production deployment Makefiles

Place `Makefile.production` at the repository root and resolve version-controlled support files under `deployment/` relative to that Makefile. Run targets from the root, for example `make -f Makefile.production install`.

Trace the selected release through CI, manifests, available lockfiles, wrappers, image recipes, ignore rules, and runtime definitions. Use the project's existing runtime. On a Linux host that supports user services, offer rootless Podman with systemd Quadlet as an alternative.

For a source build, inspect `.gitmodules` and trace each required submodule to its first consumer. Give that consumer a Make prerequisite that initializes the recorded revision (for example, `git submodule update --init --recursive`) so parallel builds preserve the order. Use the project's dependency installer, lockfile options, and release task. If the image recipe already installs dependencies and builds assets, invoke that recipe once with its configured build context. Expose `submodules` or `build` when operators need to run the step independently.

When CI supplies a prebuilt release, install the selected artifact directly using the existing runtime definitions. Scope prerequisites to the inputs and tools that deployment actually consumes.

## Common lifecycle targets

| Target | Operator contract |
| --- | --- |
| install | Prepare the selected release and install its runtime definitions. Report the release identifier, the artifacts installed, whether services started, and what the command verified. If install only registers services, report registration and give separate startup and readiness commands. |
| uninstall | Document the required service state and verify it before removing deployment-owned artifacts. List removed artifacts and print **Preserved paths** with the actual retained data and operator configuration paths or named platform resources. |

## Project-specific operations

Use the project's actual build, startup, status, log, and rollback commands. Explain what each build produces and how install selects or builds the release artifact. If the application provides a database migration target such as `migrate`, document it separately and preserve production confirmation. Distinguish reversing a database migration from restoring a retained application release. Check schema compatibility before restoring a release.

Declare action targets phony. Express ordering with prerequisite edges that also work under parallel Make. Let errors propagate. Check tools, deployment context, readable configuration, and release selection before activation. Allowlist build inputs and supply runtime secrets through the deployment platform. Trace required assets through ignore rules and final-stage copies.

Preserve persistent state across installations. Derive writable mount ownership from the runtime identity, accounting for user namespace mapping where applicable.

## Operator verification

Inspect the recipes and required configuration before using `make -f Makefile.production -n install` to review ordering. In a disposable environment, run install and verify its documented result. Start services if needed, check the running release identity, and exercise a representative request with a bounded readiness check. Repeat installation and confirm a persistent test record survives. If release rollback is supported, install a second release and verify that restoring the first works. Exercise uninstall in its required service state and confirm the documented artifacts were removed and retained data survives. Report the checks actually performed.
