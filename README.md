# Authoring Production Makefiles

This repository contains an agent skill for writing, adapting, and using Makefiles that build production container images and deploy releases.

## Usage

Point your coding agent to the [skill instructions](authoring-production-makefiles/SKILL.md) when you ask it to create, review, or use a deployment Makefile. Give it the path to the project and identify the target environment and release selector if you know them.

Run `make -f Makefile.production install` from the repository root. The production Makefile lives there, with version-controlled support files under `deployment/`. See the skill for uninstall, readiness checks, and project-specific operations.

## License

The written material in this repository is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0). See [LICENSE](LICENSE).
