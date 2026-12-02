# Authoring Production Makefiles

This repository contains an agent skill for writing, adapting, and using Makefiles that build production container images and deploy releases.

## Usage

Point your coding agent to the [skill instructions](authoring-production-makefiles/SKILL.md) when you ask it to create, review, or use a deployment Makefile. Give it the path to the project and identify the target environment and release selector if you know them.

The skill keeps the production Makefile and its supporting files in `deployment/`. Operators run `make -f deployment/Makefile.production install` from the repository root. The common lifecycle targets are `install` and `uninstall`. The skill covers how to verify readiness and retained data, and how to document project-specific operations such as database migrations when available.

## License

The written material in this repository is licensed under Creative Commons Attribution 4.0 International (CC BY 4.0). See [LICENSE](LICENSE).
