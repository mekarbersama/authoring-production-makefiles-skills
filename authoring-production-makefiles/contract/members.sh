# shellcheck shell=bash

_contract_member_resolve_name() {
    local unit=$1 section=$2 property=ExecStart command action
    local word='[[:alnum:]][[:alnum:]_.-]*'
    local named="[[:space:]]--name(=|[[:space:]]+)($word)([[:space:]]|;|$)"
    local positional="[[:space:]]${section,,}[[:space:]]+create([[:space:]]+[^;]*)?[[:space:]]+($word)[[:space:]]*(;|$)"
    if [[ $section == Pod ]]; then property=ExecStartPre; fi
    command=$(systemctl --user show "$unit" "--property=$property" --value) || return

    # The user manager expands the specifiers when loading the generated unit.
    # Containers and pods pass --name. Networks and volumes use a positional name.
    case $section in
        Container|Pod)
            action='[[:space:]]run[[:space:]]'
            if [[ $section == Pod ]]; then action='[[:space:]]pod[[:space:]]+create[[:space:]]'; fi
            if [[ $command =~ $action ]]; then
                command=${command#*"${BASH_REMATCH[0]}"}
                command=${command%%;*}
                if [[ " $command" =~ $named ]]; then
                    printf '%s\n' "${BASH_REMATCH[2]}"
                    return
                fi
            fi
            ;;
        Network|Volume)
            if [[ $command =~ $positional ]]; then
                printf '%s\n' "${BASH_REMATCH[2]}"
                return
            fi
            ;;
    esac
    printf '%s\n' -
}

# Pass the local Podman command and the paths of verified managed definitions
# in display order. Missing definitions are skipped. The caller can serialize
# this read with registration changes using the deployment lock.
contract_members() (
    local pod=$1 definition base section unit resource image id listing name
    local active enablement properties key value service
    shift
    local -a names=()
    local -A observed=()

    listing=$("$pod" ps --all --no-trunc --format '{{.Names}} {{.ImageID}}') || return
    while read -r name id; do
        if [[ -n $name && ${id#sha256:} =~ ^[0-9a-f]{64}$ ]]; then observed[$name]=$id; fi
    done <<< "$listing"

    printf 'UNIT\tACTIVE\tENABLEMENT\tPODMAN RESOURCE\tREGISTERED IMAGE\tOBSERVED IMAGE ID\n'
    for definition; do
        [[ -e $definition || -L $definition ]] || continue
        if [[ ! -f $definition || ! -r $definition || -L $definition ]]; then
            printf 'Expected a readable managed definition at %s.\n' "$definition" >&2
            return 1
        fi
        unit=${definition##*/}
        base=${unit%.*}
        section= resource=- image=- id=-
        case $unit in
            *.container) section=Container; service=$base ;;
            *.pod) section=Pod; service=$base-pod ;;
            *.network) section=Network; service=$base-network ;;
            *.volume) section=Volume; service=$base-volume ;;
        esac
        if [[ -n $section ]]; then
            contract_quadlet_resolve "$definition" || return
            contract_quadlet_values "$definition" "$section" ServiceName names || return
            if ((${#names[@]})); then service=${names[-1]}; fi
            unit=$service.service
            resource=systemd-$base
            if [[ $section == Container ]]; then
                resource=systemd-$service
                if [[ $base == *@* ]]; then resource='systemd-%p_%i'; fi
            fi
            contract_quadlet_values "$definition" "$section" "${section}Name" names || return
            if ((${#names[@]})); then resource=${names[-1]}; fi
            if [[ $resource == *%* ]]; then
                resource=$(_contract_member_resolve_name "$unit" "$section") || return
            fi
        fi
        if [[ $section == Container ]]; then
            # The owned definition records the selected release. Keep it visible
            # if a drop-in or an existing container uses a different image.
            contract_quadlet_values "$definition" Container Image names base || return
            if ((${#names[@]})); then image=${names[-1]}; fi
            id=${observed[$resource]:--}
        fi

        properties=$(systemctl --user show "$unit" --property=ActiveState,UnitFileState) || return
        active=- enablement=-
        while IFS='=' read -r key value; do
            case $key in
                ActiveState) active=${value:--} ;;
                UnitFileState) enablement=${value:--} ;;
            esac
        done <<< "$properties"
        printf '%s\t%s\t%s\t%s\t%s\t%s\n' "$unit" "$active" "$enablement" "$resource" "$image" "$id"
    done
)
