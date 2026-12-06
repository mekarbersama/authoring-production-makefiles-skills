# Authoring Production Makefiles

The deployment operator selects an application release and manages its registration and runtime on a production host.

## Language

**Application checkout**:
The managed Git clone of the application repository from which a **source revision** is selected and a **release** is built, separate from the deployment repository.
_Avoid_: Source checkout, working tree

**Source revision**:
The application commit from which a **release** is built.

**Build generation**:
The number that distinguishes successive complete builds of the same **source revision**.

**Release**:
The complete set of application images from one build, identified by its **source revision** and **build generation**.

**Registration**:
The installed unit definitions that associate a selected **release** with the application's entry unit and its workloads. A registration can be stopped and can be enabled or disabled for startup at boot.

**Deployment member**:
A systemd unit managed by the deployment, including the application's entry unit. A member can have a corresponding Podman resource, such as a container that uses an image from the selected **release**.

**Registered image**:
The image selected for a container by the installed **registration**. A container can have a **registered image** before its first start and between scheduled runs.

**Observed image**:
The image from which an existing deployment container was created, identified by its image ID.

**Unused release image**:
A recorded **release** image with no references from the installed **registration** or from any existing container. Running and stopped containers both count.

**Application readiness**:
The ability of the application's configured health or readiness endpoint to return its expected response, verified independently of service startup.

**Effective Quadlet settings**:
The settings that apply to a deployment definition after combining it with its applicable operator and deployment drop-ins, including overrides and resets.
