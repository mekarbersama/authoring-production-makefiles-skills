#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
contract=$root/authoring-production-makefiles/contract
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
die() { printf '%s\n' "$*" >&2; exit 1; }

source "$contract/quadlet-settings.sh"
XDG_RUNTIME_DIR=$fixture/runtime
XDG_CONFIG_HOME=$fixture/config
CONTRACT_QUADLET_SYSTEM_ROOT=$fixture
runtime=$XDG_RUNTIME_DIR/containers/systemd
config=$XDG_CONFIG_HOME/containers/systemd
administrator=$fixture/etc/containers/systemd/users
distribution=$fixture/usr/share/containers/systemd/users
unit=parcel-web-blue.container
definition=$config/$unit

podman_version=6.0.0
podman() {
    [[ $* == --version ]] || return 64
    printf 'podman version %s\n' "$podman_version"
}

dropin() {
    local file=$1
    mkdir -p -- "${file%/*}"
    cat > "$file"
}

dropin "$definition" <<'UNIT'
[Container]
Trace=definition
UNIT
dropin "$config/container.d/05-extension.conf" <<'UNIT'
[Container]
Trace=extension
UNIT
dropin "$config/$unit.d/10-scope.conf" <<'UNIT'
[Container]
Trace=exact
UNIT
dropin "$runtime/parcel-web-.container.d/10-scope.conf" <<'UNIT'
[Container]
Trace=shadowed-by-exact
UNIT
dropin "$runtime/parcel-.container.d/20-prefix.conf" <<'UNIT'
[Container]
Trace=shadowed-by-longer-prefix
UNIT
dropin "$config/parcel-web-.container.d/20-prefix.conf" <<'UNIT'
[Container]
Trace=long-prefix
UNIT
dropin "$runtime/$unit.d/30-root.conf" <<'UNIT'
[Container]
Trace=runtime
UNIT
dropin "$config/$unit.d/30-root.conf" <<'UNIT'
[Container]
Trace=shadowed-by-runtime
UNIT
dropin "$administrator/$EUID/$unit.d/40-administrator.conf" <<'UNIT'
[Container]
Trace=administrator-user
UNIT
dropin "$administrator/$unit.d/40-administrator.conf" <<'UNIT'
[Container]
Trace=shadowed-by-administrator-user
UNIT
dropin "$administrator/$unit.d/50-administrator.conf" <<'UNIT'
[Container]
Trace=administrator
UNIT
dropin "$distribution/$EUID/$unit.d/50-administrator.conf" <<'UNIT'
[Container]
Trace=shadowed-by-administrator
UNIT
dropin "$distribution/$EUID/$unit.d/60-distribution.conf" <<'UNIT'
[Container]
Trace=distribution-user
UNIT
dropin "$distribution/nested/$unit.d/70-distribution.conf" <<'UNIT'
[Container]
Trace=distribution
UNIT
dropin "$distribution/$((EUID + 1))/nested/$unit.d/80-foreign.conf" <<'UNIT'
[Container]
Trace=foreign-user
UNIT

contract_quadlet_values "$definition" Container Trace values
[[ "${values[*]}" == 'definition extension exact long-prefix runtime administrator-user administrator distribution-user distribution' ]] ||
    die "Wrong drop-in precedence: ${values[*]}"

podman_version=5.6.0
contract_quadlet_resolve "$definition"
contract_quadlet_values "$definition" Container Trace values
[[ "${values[*]}" == 'definition extension exact long-prefix runtime administrator-user administrator' ]] ||
    die "Podman 5 loaded distribution drop-ins: ${values[*]}"

dropin "$definition" <<'UNIT'
[Container]
Environment="OBSOLETE=old value"
Mount=obsolete
Image="localhost/parcel:initial"
UNIT
dropin "$config/$unit.d/90-values.conf" <<'UNIT'
  ; ignored
  [Container]
  Image = "localhost/parcel:final"
  Environment=
  Environment="DISPLAY_NAME=Parcel Web" \
    # A comment between continued lines is ignored.
    "REGION=west"
  Environment=DEBUG=1
  Mount=
UNIT

contract_quadlet_resolve "$definition"
contract_quadlet_values "$definition" Container Environment values
[[ "${#values[@]}" == 2 && ${values[0]} == '"DISPLAY_NAME=Parcel Web" "REGION=west"' && ${values[1]} == 'DEBUG=1' ]] ||
    die 'Environment assignments lost their quotes, reset, or continuation.'
contract_quadlet_values "$definition" Container Image values
[[ "${#values[@]}" == 2 && ${values[0]} == localhost/parcel:initial && ${values[1]} == localhost/parcel:final ]] ||
    die 'Image lookup did not preserve both unquoted assignments.'
contract_quadlet_values "$definition" Container Mount values
[[ "${#values[@]}" == 0 ]] || die 'Empty Mount did not clear earlier assignments.'

restart_policy=$config/$unit.d/95-restart.conf
dropin "$definition" <<'UNIT'
[Container]
PublishPort=127.0.0.1:8080:80
PublishPort=127.0.0.1:8081:80
[Service]
Restart=no
UNIT
dropin "$restart_policy" <<'UNIT'
[Service]
Restart=always
UNIT
contract_quadlet_resolve "$definition"

systemctl() {
    [[ $* == '--user daemon-reload' ]] || return 64
    case $reload_edit in
        shadowed)
            sed -i 's/Restart=no/Restart=on-failure/' "$definition"
            printf '# Same winner\n' >> "$restart_policy"
            ;;
        ordered)
            dropin "$definition" <<'UNIT'
[Container]
PublishPort=127.0.0.1:8081:80
PublishPort=127.0.0.1:8080:80
[Service]
Restart=on-failure
UNIT
            ;;
        *) return 64 ;;
    esac
}

reload_edit=shadowed
systemctl --user daemon-reload
contract_quadlet_refresh
contract_quadlet_values "$definition" Service Restart values
[[ "${values[*]}" == 'on-failure always' ]] || die 'Successful reload check did not refresh the validation snapshot.'

reload_edit=ordered
systemctl --user daemon-reload
if contract_quadlet_refresh 2> "$fixture/error"; then
    die 'Accepted reordered PublishPort settings during reload.'
fi
grep -Fxq "Effective Quadlet settings changed during reload for $definition. Review the settings and retry." "$fixture/error"
if contract_quadlet_refresh 2> "$fixture/error"; then
    die 'A failed reload check replaced its validation snapshot.'
fi

if contract_quadlet_require_value "$definition" Container Environment 'DEBUG=1' 2> "$fixture/error"; then
    die 'Required value accepted a duplicate assignment.'
fi
grep -Fxq "Unexpected Environment in $definition or its drop-ins." "$fixture/error"
if contract_quadlet_require_value "$definition" Service RestartSec '10' 2> "$fixture/error"; then
    die 'Required value accepted a missing directive.'
fi
contract_quadlet_require_value "$definition" Container Image localhost/parcel:final
contract_quadlet_reject_values "$definition" Container Mount EnvironmentFile
if contract_quadlet_reject_values "$definition" Container Mount Image 2> "$fixture/error"; then
    die 'Accepted a forbidden directive.'
fi
grep -Fxq "Unsupported Image in $definition or its drop-ins." "$fixture/error"

instance=$config/parcel-web@blue-green.container
dropin "$instance" <<'UNIT'
[Container]
InstanceTrace=definition
UNIT
dropin "$config/parcel-web@.container.d/10-template.conf" <<'UNIT'
[Container]
InstanceTrace=template
UNIT
dropin "$runtime/parcel-@.container.d/10-template.conf" <<'UNIT'
[Container]
InstanceTrace=shadowed-by-template
UNIT
dropin "$runtime/parcel-@.container.d/20-prefix.conf" <<'UNIT'
[Container]
InstanceTrace=template-prefix
UNIT
dropin "$config/parcel-web@blue-.container.d/30-instance-prefix.conf" <<'UNIT'
[Container]
InstanceTrace=ignored-instance-prefix
UNIT
dropin "$config/${instance##*/}.d/40-instance.conf" <<'UNIT'
[Container]
InstanceTrace=instance
UNIT
contract_quadlet_values "$instance" Container InstanceTrace values
[[ "${values[*]}" == 'definition template template-prefix instance' ]] ||
    die "Wrong instance drop-in precedence: ${values[*]}"

grep -Fxq quadlet-settings.sh "$contract/files"
printf 'Effective Quadlet settings tests passed.\n'
