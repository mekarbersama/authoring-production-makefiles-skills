# shellcheck shell=bash

declare -gA _contract_quadlet_settings=()

# Consumers may supply a checked CONTRACT_QUADLET_PODMAN_MAJOR and a
# CONTRACT_QUADLET_CONFIG_DIR. Otherwise use the local Podman and XDG config.
# CONTRACT_QUADLET_SYSTEM_ROOT prefixes the system paths for offline fixtures.
_contract_quadlet_dropins() {
    local unit=$1 extension=${1##*.} prefix=${1%.*} major version
    local system_root=${CONTRACT_QUADLET_SYSTEM_ROOT:-}
    local administrator=$system_root/etc/containers/systemd/users
    local distribution=$system_root/usr/share/containers/systemd/users
    local root directory scope file name complete template=
    local -a roots=(
        "${XDG_RUNTIME_DIR:-/run/user/$EUID}/containers/systemd"
        "${CONTRACT_QUADLET_CONFIG_DIR:-${XDG_CONFIG_HOME:-$HOME/.config}/containers/systemd}"
        "$administrator/$EUID" "$administrator"
    )
    local -a search_dirs=() scopes=("$unit.d") prune
    local -A paths=()
    local -n dropin_result=$2

    major=${CONTRACT_QUADLET_PODMAN_MAJOR:-}
    if [[ -z $major ]]; then
        version=$(podman --version) || return
        version=${version##* }
        major=${version%%.*}
    fi
    if [[ ! $major =~ ^[0-9]+$ ]]; then
        printf 'Could not determine the Podman major version.\n' >&2
        return 1
    fi
    if (( 10#$major >= 6 )); then
        roots+=("$distribution/$EUID" "$distribution")
    fi

    for root in "${roots[@]}"; do
        [[ -e $root || -L $root ]] || continue
        prune=(-name '*.d')
        if [[ $root == "$administrator" || $root == "$distribution" ]]; then
            # Numeric directories immediately under a shared root are UID roots.
            prune+=(-o '(' -path './[0-9]*' ! -path './*/*' ! -name '*[!0-9]*' ')')
        fi
        complete=
        while IFS= read -r -d '' directory; do
            if [[ -z $directory ]]; then
                complete=1
                break
            fi
            search_dirs+=("$root${directory#.}")
        done < <(
            cd -- "$root" &&
                find -L . \( "${prune[@]}" \) -prune -o -type d -print0 |
                LC_ALL=C sort -z &&
                printf '\0'
        )
        if [[ -z $complete ]]; then
            printf 'Could not search Quadlet drop-ins at %s.\n' "$root" >&2
            return 1
        fi
    done

    if [[ $prefix == *@* ]]; then
        template=@
        if [[ $prefix != *@ ]]; then scopes+=("${prefix%%@*}@.$extension.d"); fi
        prefix=${prefix%%@*}
    fi
    while [[ $prefix == *-* ]]; do
        prefix=${prefix%-*}
        if [[ -n $template ]]; then scopes+=("$prefix-@.$extension.d"); fi
        scopes+=("$prefix-.$extension.d")
    done
    scopes+=("$extension.d")

    # This runs in the settings-reading subshell so caller glob options survive.
    set +f
    unset GLOBIGNORE
    shopt -u failglob nocaseglob
    shopt -s nullglob dotglob
    # Same-name files compete by specificity, then by search-root precedence.
    for scope in "${scopes[@]}"; do
        for root in "${search_dirs[@]}"; do
            directory=$root/$scope
            [[ -e $directory || -L $directory ]] || continue
            if [[ ! -d $directory || ! -r $directory || ! -x $directory ]]; then
                printf 'Could not read Quadlet drop-in directory at %s.\n' "$directory" >&2
                return 1
            fi
            for file in "$directory/"*.conf; do
                name=${file##*/}
                if [[ ! ${paths[$name]+present} ]]; then paths[$name]=$file; fi
            done
        done
    done

    dropin_result=()
    if (( ${#paths[@]} )); then
        while IFS= read -r -d '' name; do
            dropin_result+=("${paths[$name]}")
        done < <(printf '%s\0' "${!paths[@]}" | LC_ALL=C sort -z)
    fi
}

_contract_quadlet_read_files() (
    set -o pipefail
    local input
    for input; do
        if [[ ! -f $input || ! -r $input ]]; then
            printf 'Expected a readable Quadlet file at %s.\n' "$input" >&2
            exit 1
        fi
    done
    LC_ALL=C awk '
        FNR == 1 { section = pending = "" }
        {
            sub(/^[ \t]+/, ""); sub(/[ \t\r]+$/, "")
            if (/^[#;]/ || $0 == "") next
            if (sub(/\\$/, "")) { pending = pending $0; next }
            $0 = pending $0; pending = ""
        }
        /^\[[^][]+\]$/ { section = $0; next }
        /^[[:alnum:]_-]+[ \t]*=/ && section != "" {
            name = section $0; sub(/[ \t]*=.*/, "", name)
            sub(/^[^=]*=[ \t]*/, "")
            if ($0 == "") { delete records[name]; next }
            records[name] = records[name] name "\t" $0 "\n"
        }
        END { for (name in records) printf "%s", records[name] }
    ' "$@" | LC_ALL=C sort -s -t $'\t' -k1,1
)

_contract_quadlet_read() (
    set -o pipefail
    local definition=$1
    local -a dropins
    _contract_quadlet_dropins "${definition##*/}" dropins || exit $?
    _contract_quadlet_read_files "$definition" "${dropins[@]}"
)

# Snapshot the definition in this shell for validation and the reload check.
contract_quadlet_resolve() {
    local _cq_definition=$1 _cq_snapshot
    _cq_snapshot=$(_contract_quadlet_read "$_cq_definition") || return
    _contract_quadlet_settings[$_cq_definition]=$_cq_snapshot
}

# Return all surviving assignments in merge order, including duplicate scalars
# so the consumer can impose stricter validation than the Quadlet generator.
# Pass base as the fifth argument to read the definition on its own.
contract_quadlet_values() {
    local _cq_definition=$1 _cq_key=$3 _cq_prefix="[$2]$3"$'\t' _cq_line _cq_value _cq_values
    local -n _cq_result=$4
    _cq_result=()
    if [[ ${5:-} == base ]]; then
        _cq_values=$(_contract_quadlet_read_files "$_cq_definition") || return
    else
        if [[ ! ${_contract_quadlet_settings[$_cq_definition]+loaded} ]]; then
            contract_quadlet_resolve "$_cq_definition" || return
        fi
        _cq_values=${_contract_quadlet_settings[$_cq_definition]}
    fi
    while IFS= read -r _cq_line; do
        [[ $_cq_line == "$_cq_prefix"* ]] || continue
        _cq_value=${_cq_line#"$_cq_prefix"}
        if [[ $_cq_key != Environment && $_cq_value == \"*\" ]]; then
            _cq_value=${_cq_value:1:-1}
        fi
        _cq_result+=("$_cq_value")
    done <<< "$_cq_values"
}

# These directives use the last surviving assignment. Preserve every
# surviving assignment for ordered directives and for unfamiliar keys.
_contract_quadlet_effective() (
    set -o pipefail
    LC_ALL=C awk -F '\t' '
        $1 ~ /^\[Container\](Image|Pull|Pod|ContainerName|Exec|LogDriver|Notify|HealthCmd|HealthInterval|HealthRetries|HealthStartPeriod|HealthTimeout|StopSignal|StopTimeout|UserNS)$/ ||
        $1 ~ /^\[Pod\](PodName|ExitPolicy|UserNS)$/ ||
        $1 ~ /^\[Network\](NetworkName|Driver)$/ ||
        $1 ~ /^\[Volume\]VolumeName$/ ||
        $1 ~ /^\[Unit\]Description$/ ||
        $1 ~ /^\[Service\](Restart|RestartSec|Type|RemainAfterExit|TimeoutStartSec|TimeoutStopSec|WorkingDirectory|RootDirectory|User|Group|MemoryMax|MemoryHigh|MemoryLow|MemoryMin|TasksMax|CPUWeight|IOWeight|UMask|Nice|OOMScoreAdjust)$/ {
            scalar[$1] = $0
            next
        }
        { print }
        END { for (name in scalar) print scalar[name] }
    ' | LC_ALL=C sort -s -t $'\t' -k1,1
)

# Call after daemon-reload, with the snapshots used to validate registration
# still in this shell. The caller rolls back registration on failure.
contract_quadlet_refresh() {
    local definition before after snapshot
    local -A refreshed=()
    for definition in "${!_contract_quadlet_settings[@]}"; do
        snapshot=$(_contract_quadlet_read "$definition") || return
        refreshed[$definition]=$snapshot
        [[ $snapshot != "${_contract_quadlet_settings[$definition]}" ]] || continue
        before=$(_contract_quadlet_effective <<< "${_contract_quadlet_settings[$definition]}") || return
        after=$(_contract_quadlet_effective <<< "$snapshot") || return
        if [[ $before != "$after" ]]; then
            printf 'Effective Quadlet settings changed during reload for %s. Review the settings and retry.\n' "$definition" >&2
            return 1
        fi
    done
    for definition in "${!refreshed[@]}"; do
        _contract_quadlet_settings[$definition]=${refreshed[$definition]}
    done
}

contract_quadlet_require_value() {
    local definition=$1 section=$2 key=$3 expected=$4
    local -a _cq_found
    contract_quadlet_values "$definition" "$section" "$key" _cq_found || return
    if [[ ${#_cq_found[@]} != 1 || ${_cq_found[0]} != "$expected" ]]; then
        printf 'Unexpected %s in %s or its drop-ins.\n' "$key" "$definition" >&2
        return 1
    fi
}

contract_quadlet_reject_values() {
    local definition=$1 section=$2 key
    local -a _cq_found
    shift 2
    for key; do
        contract_quadlet_values "$definition" "$section" "$key" _cq_found || return
        if [[ ${#_cq_found[@]} != 0 ]]; then
            printf 'Unsupported %s in %s or its drop-ins.\n' "$key" "$definition" >&2
            return 1
        fi
    done
}
