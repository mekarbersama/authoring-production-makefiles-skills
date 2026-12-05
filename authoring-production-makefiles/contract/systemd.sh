# shellcheck shell=bash

_contract_systemd_reload_error() {
    printf 'systemd reload failed for %s. Retry with systemctl --user daemon-reload.\n' "$1" >&2
}

_contract_boot_policy() {
    printf '%s\n' '# Managed by the production Makefile boot policy' '[Install]' 'WantedBy=default.target'
}

_contract_restore_boot_policy() {
    local saved=$1 policy=$2
    if ln -T -- "$saved" "$policy"; then return; fi
    printf 'Boot policy changed concurrently. Recover the previous file from %s.\n' "$saved" >&2
    return 1
}

_contract_quadlet_boot() (
    local action=$1 entry=$2 definition=$3 directory=$3.d
    local policy=$directory/90-production-boot.conf stage= dependencies changed=
    [[ -f $definition && ! -L $definition && ! -L $directory ]] || {
        printf 'Expected a local Quadlet definition and drop-in directory at %s.\n' "$definition" >&2
        exit 1
    }

    if [[ -e $policy || -L $policy ]]; then
        if [[ ! -f $policy || -L $policy ]] || ! cmp -s "$policy" <(_contract_boot_policy); then
            printf 'Refusing to change operator-owned boot policy at %s.\n' "$policy" >&2
            exit 1
        fi
        if [[ $action == disable ]]; then
            stage=$(mktemp -d "$directory/.boot.XXXXXXXX") || exit
            mv -T -- "$policy" "$stage/previous" || exit
            if [[ -L $stage/previous ]] || ! cmp -s "$stage/previous" <(_contract_boot_policy); then
                _contract_restore_boot_policy "$stage/previous" "$policy" && rm -rf -- "$stage"
                exit 1
            fi
            changed=disabled
        fi
    elif [[ $action == enable ]]; then
        mkdir -p -- "$directory" || exit
        stage=$(mktemp -d "$directory/.boot.XXXXXXXX") || exit
        _contract_boot_policy > "$stage/next" &&
            chmod 0644 "$stage/next" &&
            ln -T -- "$stage/next" "$policy" || exit
        changed=enabled
    fi

    if ! systemctl --user daemon-reload; then
        case $changed in
            disabled)
                if _contract_restore_boot_policy "$stage/previous" "$policy"; then
                    rm -rf -- "$stage"
                fi
                ;;
            enabled)
                if [[ $policy -ef $stage/next ]] && cmp -s "$policy" <(_contract_boot_policy); then
                    rm -- "$policy" && rm -rf -- "$stage"
                else
                    printf 'Boot policy changed concurrently at %s.\n' "$policy" >&2
                fi
                ;;
        esac
        systemctl --user daemon-reload || :
        _contract_systemd_reload_error "$entry"
        exit 1
    fi
    if [[ -n $stage ]]; then rm -rf -- "$stage" || exit; fi

    # Generated services have UnitFileState=generated regardless of the
    # effective [Install] links. Inspect the manager's loaded dependencies.
    dependencies=$(systemctl --user show "$entry" --value \
        --property=WantedBy --property=RequiredBy --property=UpheldBy) || exit
    if [[ $action == disable && $dependencies =~ [^[:space:]] ]]; then
        printf '%s is still pulled in by %s. Check operator boot policy and its unit dependencies.\n' \
            "$entry" "${dependencies//$'\n'/ }" >&2
        exit 1
    fi
    if [[ $action == enable && ! $dependencies =~ (^|[[:space:]])default\.target($|[[:space:]]) ]]; then
        printf '%s was not enabled by default.target. Check the Quadlet boot policy in %s.\n' "$entry" "$directory" >&2
        exit 1
    fi
)

_contract_native_boot() {
    local action=$1 entry=$2 before after undo=
    before=$(systemctl --user is-enabled "$entry") || :
    case $before in
        enabled) if [[ $action == disable ]]; then undo=enable; fi ;;
        disabled|enabled-runtime) if [[ $action == enable ]]; then undo=disable; fi ;;
        *)
            printf 'Cannot change startup policy for %s (systemd state: %s).\n' "$entry" "${before:-unknown}" >&2
            return 1
            ;;
    esac
    systemctl --user --no-reload "$action" "$entry" || return
    if ! systemctl --user daemon-reload; then
        if [[ -n $undo ]]; then
            systemctl --user --no-reload "$undo" "$entry" ||
                printf 'Could not restore the prior startup policy for %s.\n' "$entry" >&2
        fi
        systemctl --user daemon-reload || :
        _contract_systemd_reload_error "$entry"
        return 1
    fi
    if [[ $action == disable ]]; then
        after=$(systemctl --user is-enabled "$entry") || :
        if [[ $after != disabled ]]; then
            printf '%s may still start automatically (systemd state: %s).\n' "$entry" "${after:-unknown}" >&2
            return 1
        fi
    fi
}

# The caller owns the deployment mutation lock for mutating actions and
# verifies ownership of the installed definition before changing boot policy.
contract_systemd() {
    local action=$1 entry=$2 boot_mechanism=$3 definition=$4 unit
    shift 4
    local -a units=("$entry" "$@") journal=()
    case $action in
        start|stop|restart) systemctl --user "$action" "$entry" ;;
        daemon-reload) systemctl --user daemon-reload ;;
        reset-failed) systemctl --user reset-failed "${units[@]}" ;;
        status) systemctl --user --no-pager status "${units[@]}" ;;
        logs)
            for unit in "${units[@]}"; do journal+=(--unit "$unit"); done
            journalctl --user --no-pager -n 100 --follow "${journal[@]}"
            ;;
        enable|disable)
            case $boot_mechanism in
                quadlet) _contract_quadlet_boot "$action" "$entry" "$definition" ;;
                native) _contract_native_boot "$action" "$entry" ;;
                *) printf 'Unknown boot mechanism: %s.\n' "$boot_mechanism" >&2; return 1 ;;
            esac
            ;;
        *) printf 'Unknown systemd operation: %s.\n' "$action" >&2; return 1 ;;
    esac
}
