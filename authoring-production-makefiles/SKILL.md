---
name: authoring-production-makefiles
description: Use when creating, adapting, or using a Makefile to build production container images, deploy a release, inspect services, or manage rollback and cleanup.
---

# Production deployment Makefiles

Trace a release before writing recipes. Inspect image stages, ignore rules, package scripts, CI publishing steps, service definitions, and operator commands. Identify the release source, runtime services, readiness signal, and persistent paths. Reuse existing commands and naming.

| Target | Operator contract |
| --- | --- |
| build | Build the required runtime images under one release identifier. Share prerequisites when build tools or generated artifacts overlap. Fail early on missing inputs and explain how to obtain them. |
| deploy | For host-built releases, depend on the production build. For published images, resolve and pull the selected release. Activate those exact images and run a bounded readiness check. Surface failure and point to service status and logs. |
| status | Report the running image identity and service state. |
| logs | Show deployment logs through the service manager. |
| rollback | When supported, reactivate a retained release and repeat the deploy readiness check. Verify compatibility with the current database schema. Handle database rollback separately. |

Declare action targets phony. Express ordering with prerequisite edges that also work under parallel Make. Let errors propagate. Check tools, deployment context, readable configuration, and release selection before activation. Allowlist build inputs and supply runtime secrets through the deployment platform. Trace required assets through ignore rules and final-stage copies.

Add install when host provisioning has a distinct completion condition. Explain whether it starts services. Preserve persistent state across deploys. Derive writable mount ownership from the runtime identity, accounting for user namespace mapping. Keep migrations separately invocable and preserve production confirmation. If uninstall is needed, check that services have stopped, remove deployment-owned artifacts, and report retained configuration and data.

## Operator verification

From a fresh checkout, identify the Makefile, target environment, release selector, and required configuration. Inspect recipes and use `make -f FILE -n deploy` to check order. In a disposable environment run build, deploy, and status with the project's release selector. Exercise a representative request. Repeat deployment and check that a persistent test record survives. Deploy a second release before testing rollback, then verify the first release serves again. For registry delivery, compare the running image digest with the selected registry digest. Report the checks actually performed.
