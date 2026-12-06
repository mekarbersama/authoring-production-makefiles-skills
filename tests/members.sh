#!/usr/bin/env bash
set -euo pipefail

contract=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../authoring-production-makefiles/contract" && pwd)
# shellcheck source=../authoring-production-makefiles/contract/quadlet-settings.sh
source "$contract/quadlet-settings.sh"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export PATH="$fixture:$PATH"
export XDG_RUNTIME_DIR=$fixture/runtime
export CONTRACT_QUADLET_CONFIG_DIR=$fixture/quadlets
export CONTRACT_QUADLET_SYSTEM_ROOT=$fixture/system
export CONTRACT_QUADLET_PODMAN_MAJOR=6
units=$fixture/units
quadlet=$CONTRACT_QUADLET_CONFIG_DIR
mkdir -p -- "$units" "$quadlet/parcel.container.d" "$quadlet/parcel-new.container.d" "$quadlet/container.d"

printf '[Unit]\nDescription=Parcel\n' > "$units/parcel.target"
printf '[Timer]\nOnCalendar=daily\n' > "$units/parcel-job.timer"
printf '[Service]\nType=oneshot\n' > "$units/parcel-release-check.service"
printf '[Pod]\nPodName=pod-%%N\n' > "$quadlet/parcel.pod"
printf '[Container]\nImage = "localhost/parcel:registered"\nContainerName=base-parcel\n' > "$quadlet/parcel.container"
printf '[Container]\nImage=localhost/parcel:worker\n' > "$quadlet/parcel-worker.container"
printf '[Container]\nImage=localhost/parcel:new\n' > "$quadlet/parcel-new.container"
printf '[Container]\nContainerName=%%i\n' > "$quadlet/parcel-new.container.d/90-name.conf"
printf '[Network]\nNetworkName=net-%%N\n' > "$quadlet/parcel.network"
printf '[Volume]\nVolumeName=vol-%%N\n' > "$quadlet/parcel.volume"
printf '[Container]\nContainerName=shared-role\n' > "$quadlet/container.d/30-name.conf"
printf '[Container]\nContainerName=\nContainerName=site-%%N\nServiceName=parcel-web\nImage=localhost/parcel:operator\n' > "$quadlet/parcel.container.d/90-operator.conf"

export MEMBER_IMAGE_ID=abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789
cat > "$fixture/podman" <<'PODMAN'
#!/usr/bin/env bash
set -eu
[[ $* == 'ps --all --no-trunc --format {{.Names}} {{.ImageID}}' ]] || exit 64
printf '%s %s\n' unrelated "$MEMBER_IMAGE_ID" site-parcel-web "$MEMBER_IMAGE_ID"
PODMAN
cat > "$fixture/systemctl" <<'SYSTEMCTL'
#!/usr/bin/env bash
set -eu
[[ $1 == --user && $2 == show ]] || exit 64
case "$3 $4" in
    'parcel.target --property=ActiveState,UnitFileState')
        printf 'ActiveState=inactive\nUnitFileState=disabled\n' ;;
    'parcel-job.timer --property=ActiveState,UnitFileState')
        printf 'ActiveState=inactive\nUnitFileState=static\n' ;;
    'parcel-release-check.service --property=ActiveState,UnitFileState')
        printf 'ActiveState=inactive\nUnitFileState=\n' ;;
    *.service\ --property=ActiveState,UnitFileState)
        printf 'ActiveState=inactive\nUnitFileState=generated\n' ;;
    'parcel-web.service --property=ExecStart')
        printf '{ path=/usr/bin/podman ; argv[]=/usr/bin/podman run --name=site-parcel-web --rm localhost/parcel:operator ; ignore_errors=no ; }\n' ;;
    'parcel-pod.service --property=ExecStartPre')
        printf '{ path=/usr/bin/podman ; argv[]=/usr/bin/podman pod create --replace --name pod-parcel-pod ; ignore_errors=no ; }\n' ;;
    'parcel-network.service --property=ExecStart')
        printf '{ path=/usr/bin/podman ; argv[]=/usr/bin/podman network create --ignore net-parcel-network ; ignore_errors=no ; }\n' ;;
    'parcel-volume.service --property=ExecStart')
        printf '{ path=/usr/bin/podman ; argv[]=/usr/bin/podman volume create --ignore vol-parcel-volume ; ignore_errors=no ; }\n' ;;
    'parcel-new.service --property=ExecStart')
        printf '\n' ;;
    *) printf 'Unexpected systemctl command: %s\n' "$*" >&2; exit 64 ;;
esac
SYSTEMCTL
chmod +x -- "$fixture/podman" "$fixture/systemctl"

# shellcheck source=../authoring-production-makefiles/contract/members.sh
source "$contract/members.sh"
contract_members podman "$units/parcel.target" "$units/parcel-release-check.service" "$units/parcel-job.timer" \
    "$quadlet/parcel.pod" "$quadlet/parcel.network" "$quadlet/parcel.volume" \
    "$quadlet/parcel.container" "$quadlet/parcel-worker.container" "$quadlet/parcel-new.container" \
    "$quadlet/absent.container" > "$fixture/members"

{
    printf 'UNIT\tACTIVE\tENABLEMENT\tPODMAN RESOURCE\tREGISTERED IMAGE\tOBSERVED IMAGE ID\n'
    printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
        parcel.target inactive disabled - - - \
        parcel-release-check.service inactive - - - - \
        parcel-job.timer inactive static - - - \
        parcel-pod.service inactive generated pod-parcel-pod - - \
        parcel-network.service inactive generated net-parcel-network - - \
        parcel-volume.service inactive generated vol-parcel-volume - - \
        parcel-web.service inactive generated site-parcel-web localhost/parcel:registered "$MEMBER_IMAGE_ID" \
        parcel-worker.service inactive generated shared-role localhost/parcel:worker - \
        parcel-new.service inactive generated - localhost/parcel:new -
} > "$fixture/expected"
diff -u -- "$fixture/expected" "$fixture/members"
printf 'Member inventory tests passed.\n'
