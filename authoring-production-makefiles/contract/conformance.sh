# shellcheck shell=bash

# Run this against a fresh, stopped, disposable deployment.
#
# - contract_make ARGS... invokes GNU Make in the consumer deployment checkout.
# - contract_fixture names a writable directory for assertion artifacts.
# - contract_checkout names the initially absent application checkout.
# - contract_remote names a local Git remote that the suite can rename.
# - contract_sha is a published pin that differs from the release branch tip.
# - contract_definitions and contract_image_names are parallel arrays of
#   installed definition paths and image names without tags. Include the entry
#   definition with the pinned image inventory. Use an empty name for a
#   definition without an application Image= line. Rebuilds in the fixture
#   must produce distinct image IDs.
# - contract_entry names the entry unit. contract_members lists the remaining
#   deployment members in order, including units without registered images.
# - contract_host_log is an initialized file where systemctl and journalctl
#   doubles append the executable name followed by each argument rendered with
#   Bash %q. The journal double must return immediately when asked to follow.
# - contract_snapshot prints a stable projection of the checkout, local image
#   store, deployment state and installed files, including boot and runtime
#   state. Include path existence and file contents or hashes. Exclude the
#   host log and conformance artifacts.
# - contract_boot_state prints enabled or disabled for startup at boot.
# - contract_runtime_state prints a stable projection of the managed units'
#   runtime state so the same running state compares equal after start or restart.
# - contract_stored_image_id REF prints the local image ID for a complete image
#   reference, with or without the sha256: prefix, and fails when it is absent.
#
# The observation functions must leave the fixture state unchanged.
contract_conformance() (
    local index action unit name headings active stopped output=$contract_fixture/contract-output
    local -a units=("$contract_entry" "${contract_members[@]}") journal_args=()

    cp -- "$contract_host_log" "$contract_fixture/contract-host-before" || exit
    contract_snapshot > "$contract_fixture/contract-before" || exit
    contract_make -n install > "$output" || _contract_case_failure 'Dry-run install failed.'
    _contract_expect_unchanged_state 'Dry-run install'
    cmp -s -- "$contract_host_log" "$contract_fixture/contract-host-before" ||
        _contract_case_failure 'Dry-run install contacted the user manager or journal.'
    [[ ! -e $contract_checkout && ! -L $contract_checkout ]] ||
        _contract_case_failure 'Dry-run install created the application checkout.'
    _contract_expect_rejected rebuild RESTART=1

    contract_make install "COMMIT=$contract_sha" || _contract_case_failure 'Pinned install failed.'
    [[ $(git -C "$contract_checkout" rev-parse HEAD) == "$contract_sha" ]] ||
        _contract_case_failure 'Install did not select the published pin.'
    _contract_expect_installed_generation 0
    for index in "${!contract_definitions[@]}"; do
        cp -- "${contract_definitions[index]}" "$contract_fixture/contract-installed-$index" || exit
    done

    _contract_with_offline_remote _contract_offline_build || exit
    contract_make install "COMMIT=$contract_sha" || _contract_case_failure 'Generation 1 install failed.'
    _contract_expect_installed_generation 1
    contract_make -j build install "COMMIT=$contract_sha" REBUILD=1 ||
        _contract_case_failure 'Parallel build and install failed.'
    _contract_expect_installed_generation 2
    contract_make build > "$output" || _contract_case_failure 'Build after parallel build and install failed.'
    for name in "${contract_image_names[@]}"; do
        [[ -n $name ]] || continue
        grep -Fxq -- "Reused $name:$contract_sha-2" "$output" ||
            _contract_case_failure 'Parallel build and install produced an unexpected latest generation.'
    done
    contract_make repo-clean || _contract_case_failure 'Cleanup failed.'
    [[ ! -e $contract_checkout && ! -L $contract_checkout ]] ||
        _contract_case_failure 'Cleanup left the application checkout.'
    _contract_with_offline_remote _contract_exact_install || exit

    _contract_check_members "$output" "${units[@]}"
    _contract_check_rebuild
    contract_make help > "$output" || _contract_case_failure 'Help failed.'
    headings=$(sed -nE 's/^[[:space:]]*(Release|Service|Application & Data|Options|Development):?[[:space:]]*$/\1/p' "$output") || exit
    [[ $headings == $'Release\nService\nApplication & Data\nOptions\nDevelopment' ]] ||
        _contract_case_failure 'Help did not print the five groups in order.'
    sed -n '/^[[:space:]]*Release:*[[:space:]]*$/,/^[[:space:]]*Service:*[[:space:]]*$/p' "$output" |
        grep -E '^[[:space:]]+rebuild([[:space:]]|$)' > /dev/null ||
        _contract_case_failure 'Help omitted rebuild under Release.'
    for name in UNSAFE RESTART; do
        sed -n '/^[[:space:]]*Options:*[[:space:]]*$/,/^[[:space:]]*Development:*[[:space:]]*$/p' "$output" |
            grep -E "^[[:space:]]+$name(=|[[:space:]]|$)" > /dev/null ||
            _contract_case_failure "Help omitted $name under Options."
    done
    if grep -Eq 'image-prune|DRY_RUN' "$output"; then
        _contract_case_failure 'Help listed a retired image-prune target or DRY_RUN option.'
    fi

    _contract_check_host_call daemon-reload systemctl --user daemon-reload
    _contract_check_boot_policy enable enabled
    stopped=$(contract_runtime_state) || exit
    _contract_check_host_call start systemctl --user start "$contract_entry"
    active=$(contract_runtime_state) || exit
    [[ $active != "$stopped" ]] || _contract_case_failure 'Start did not change the stopped runtime state.'
    _contract_check_boot_policy disable disabled
    _contract_check_host_call restart systemctl --user restart "$contract_entry"
    _contract_check_host_call status systemctl --user status "$contract_entry"
    for unit in "${units[@]}"; do journal_args+=(--unit "$unit"); done
    _contract_check_host_call logs journalctl --user --no-pager -n 100 --follow "${journal_args[@]}"
    _contract_check_host_call reset-failed systemctl --user reset-failed "${units[@]}"
    _contract_check_live_registration
    _contract_check_host_call stop systemctl --user stop "$contract_entry"
    _contract_check_unsafe_options
    _contract_check_restart_options "$active"

    for action in clone clean check-contract image-prune; do
        if LC_ALL=C contract_make "$action" > "$output" 2>&1; then
            _contract_case_failure "Retired Make target still exists: $action."
        fi
        grep -Fq -- "No rule to make target '$action'." "$output" ||
            _contract_case_failure "Make did not reject the retired target $action as unknown."
    done
    printf 'Public production contract passed for %s.\n' "$contract_entry"
)

_contract_expect_unchanged_state() {
    local action=$1
    contract_snapshot > "$contract_fixture/contract-after" || exit
    cmp -s -- "$contract_fixture/contract-before" "$contract_fixture/contract-after" ||
        _contract_case_failure "$action changed deployment fixture state."
}

_contract_expect_rejected() {
    local before output=$contract_fixture/contract-output runtime
    before=$(wc -l < "$contract_host_log") || exit
    runtime=$(contract_runtime_state) || exit
    if contract_make "$@" > "$output" 2>&1; then
        _contract_case_failure "Make accepted a request that should fail: $*."
    fi
    _contract_expect_unchanged_runtime "$before" "$runtime" "$* (rejected)"
}

_contract_expect_rejected_option() {
    contract_snapshot > "$contract_fixture/contract-before" || exit
    _contract_expect_rejected "$@"
    _contract_expect_unchanged_state "$* (rejected)"
}

_contract_check_rebuild() {
    local old_ids new_ids option before runtime
    for option in "COMMIT=$contract_sha" GENERATION=0 REBUILD=0 COMMIT= GENERATION= REBUILD=; do
        _contract_expect_rejected_option rebuild "$option"
    done
    _contract_with_offline_remote _contract_expect_rejected rebuild RESTART=1 || exit
    _contract_expect_original_registration 'Rejected rebuild'
    old_ids=$(_contract_registered_ids 0) || exit

    before=$(wc -l < "$contract_host_log") || exit
    runtime=$(contract_runtime_state) || exit
    contract_make rebuild UNSAFE=0 RESTART=0 || _contract_case_failure 'Rebuild failed.'
    _contract_expect_unchanged_runtime "$before" "$runtime" 'Rebuild with RESTART=0'
    [[ $(git -C "$contract_checkout" rev-parse HEAD) == "$contract_sha" ]] ||
        _contract_case_failure 'Rebuild did not recreate the application checkout at the installed source revision.'
    _contract_expect_installed_generation 3
    new_ids=$(_contract_registered_ids 3) || exit
    awk 'NR == FNR {previous[NR] = $0; next} $0 == previous[FNR] {exit 1}' \
        <(printf '%s\n' "$old_ids") <(printf '%s\n' "$new_ids") ||
        _contract_case_failure 'Rebuild did not update every pinned image ID.'
}

_contract_check_live_registration() {
    local before runtime generation action
    local -a args
    _contract_expect_rejected uninstall
    for action in install rebuild; do
        args=("$action")
        generation=4
        if [[ $action == install ]]; then
            args+=("COMMIT=$contract_sha" GENERATION=0)
            generation=0
        fi
        _contract_expect_rejected "${args[@]}"
        _contract_expect_rejected "${args[@]}" UNSAFE=0

        before=$(wc -l < "$contract_host_log") || exit
        runtime=$(contract_runtime_state) || exit
        contract_make "${args[@]}" UNSAFE=1 RESTART=0 ||
            _contract_case_failure "Live $action with UNSAFE=1 failed."
        _contract_expect_installed_generation "$generation"
        _contract_expect_unchanged_runtime "$before" "$runtime" "Live $action with RESTART=0"
    done
}

_contract_check_unsafe_options() {
    local option
    for option in UNSAFE=2 UNSAFE=; do
        _contract_expect_rejected_option install "COMMIT=$contract_sha" GENERATION=0 "$option"
        _contract_expect_rejected_option rebuild "$option"
    done
    _contract_expect_rejected_option uninstall UNSAFE=1
}

_contract_check_restart_options() {
    local active=$1 option
    local -a install_args=(install "COMMIT=$contract_sha" GENERATION=0)
    for option in RESTART=2 RESTART=; do
        _contract_expect_rejected_option "${install_args[@]}" "$option"
        _contract_expect_rejected_option rebuild "$option"
    done
    _contract_expect_rejected_option uninstall RESTART=1
    _contract_expect_rejected install "COMMIT=$contract_sha" GENERATION=999 RESTART=1

    _contract_expect_restart "$active" "${install_args[@]}" RESTART=1
    _contract_expect_installed_generation 0
    _contract_expect_restart "$active" "${install_args[@]}" UNSAFE=1 RESTART=1
    _contract_expect_installed_generation 0
    _contract_check_host_call stop systemctl --user stop "$contract_entry"

    _contract_expect_restart "$active" rebuild RESTART=1
    _contract_expect_installed_generation 5
    _contract_expect_restart "$active" rebuild UNSAFE=1 RESTART=1
    _contract_expect_installed_generation 6
    _contract_check_host_call stop systemctl --user stop "$contract_entry"
}

_contract_expect_restart() {
    local active=$1 before expected current
    local -a registration_calls
    shift
    before=$(wc -l < "$contract_host_log") || exit
    contract_make "$@" || _contract_case_failure "Make failed with RESTART=1: $*."
    printf -v expected 'systemctl --user restart %q' "$contract_entry"
    [[ $(_contract_runtime_calls "$before") == "$expected" ]] ||
        _contract_case_failure "Expected one restart of the entry unit: $*."
    mapfile -t registration_calls < <(tail -n "+$((before + 1))" "$contract_host_log" |
        grep -E '^systemctl --user (daemon-reload|restart)( |$)')
    if ((${#registration_calls[@]} < 2)) || [[ ${registration_calls[-1]} != "$expected" ]]; then
        _contract_case_failure "Expected restart after the registration reload: $*."
    fi
    current=$(contract_runtime_state) || exit
    [[ $current == "$active" ]] ||
        _contract_case_failure "Expected a running deployment after restart: $*."
}

_contract_runtime_calls() {
    local before=$1
    tail -n "+$((before + 1))" "$contract_host_log" |
        grep -E '^systemctl (.* )?(--now|start|stop|restart|try-restart|reload-or-restart|reload-or-try-restart|kill|isolate)( |$)' || :
}

_contract_expect_unchanged_runtime() {
    local before=$1 runtime=$2 action=$3 current
    current=$(contract_runtime_state) || exit
    [[ $current == "$runtime" ]] || _contract_case_failure "$action changed runtime state."
    [[ -z $(_contract_runtime_calls "$before") ]] ||
        _contract_case_failure "$action requested a runtime change."
}

_contract_registered_ids() {
    local generation=$1 tag=$contract_sha name image id stored_id
    local -A checked=()
    if ((generation > 0)); then tag+=-$generation; fi
    for name in "${contract_image_names[@]}"; do
        [[ -n $name && ! ${checked[$name]+checked} ]] || continue
        checked[$name]=1
        image=$name:$tag
        id=$(awk -v pin="Image=$image" '$1 == "#" && $2 == pin && NF == 3 {print $3}' \
            "${contract_definitions[@]}") || exit
        [[ $id =~ ^[0-9a-f]{64}$ ]] ||
            _contract_case_failure "Expected one pinned image ID for $image."
        stored_id=$(contract_stored_image_id "$image") ||
            _contract_case_failure "Could not inspect the stored image ID for $image."
        [[ ${stored_id#sha256:} == "$id" ]] ||
            _contract_case_failure "Pinned image ID did not match the stored image for $image."
        printf '%s\n' "$id"
    done
}

_contract_check_members() {
    local output=$1 unit listed image name
    shift
    contract_make members > "$output" || _contract_case_failure 'Member inventory failed.'
    grep -Fxq $'UNIT\tACTIVE\tENABLEMENT\tPODMAN RESOURCE\tREGISTERED IMAGE\tOBSERVED IMAGE ID' "$output" ||
        _contract_case_failure 'Member inventory did not print the expected columns.'
    listed=$(awk -F '\t' 'NF == 6 {print $1}' "$output") || exit
    for unit; do
        grep -Fxq -- "$unit" <<< "$listed" ||
            _contract_case_failure "Member inventory omitted $unit."
    done
    for name in "${contract_image_names[@]}"; do
        [[ -n $name ]] || continue
        image=$name:$contract_sha
        awk -F '\t' -v image="$image" 'NF == 6 && $5 == image {found = 1} END {exit !found}' "$output" ||
            _contract_case_failure "Member inventory omitted registered image $image."
    done
}

_contract_check_host_call() {
    local action=$1 command=$2 expected args before actual
    shift 2
    printf -v args ' %q' "$@"
    expected=$command$args
    before=$(wc -l < "$contract_host_log") || exit
    contract_make "$action" || _contract_case_failure "Make target $action failed."
    if [[ $command == journalctl ]]; then
        actual=$(tail -n "+$((before + 1))" "$contract_host_log" | grep -E "^$command( |$)") || :
    else
        actual=$(tail -n "+$((before + 1))" "$contract_host_log" |
            grep -E "^$command (.* )?$action( |$)") || :
    fi
    if [[ $action == status ]]; then
        actual=${actual/#systemctl --user --no-pager status /systemctl --user status }
    fi
    [[ $actual == "$expected" ]] ||
        _contract_case_failure "$action did not make the expected host call: $expected."
}

_contract_check_boot_policy() {
    local action=$1 expected=$2 runtime before attempt boot
    runtime=$(contract_runtime_state) || exit
    for attempt in 1 2; do
        before=$(wc -l < "$contract_host_log") || exit
        contract_make "$action" || _contract_case_failure "Make target $action failed on attempt $attempt."
        boot=$(contract_boot_state) || exit
        [[ $boot == "$expected" ]] ||
            _contract_case_failure "$action did not leave boot policy $expected on attempt $attempt."
        _contract_expect_unchanged_runtime "$before" "$runtime" "$action on attempt $attempt"
    done
}

_contract_with_offline_remote() (
    local offline=$contract_remote.offline
    [[ ! -e $offline && ! -L $offline ]] ||
        _contract_case_failure "Offline remote path already exists: $offline"
    mv -T -- "$contract_remote" "$offline" || exit
    trap 'mv -T -- "$offline" "$contract_remote" || exit 1' EXIT
    "$@"
)

_contract_offline_build() {
    contract_make build || _contract_case_failure 'Offline build failed.'
    _contract_expect_original_registration 'Offline build'
    contract_make build REBUILD=1 || _contract_case_failure 'Offline forced build failed.'
    _contract_expect_original_registration 'Offline forced build'
}

_contract_exact_install() {
    contract_make install "COMMIT=$contract_sha" GENERATION=0 ||
        _contract_case_failure 'Exact install of generation 0 failed with the remote offline.'
    [[ ! -e $contract_checkout && ! -L $contract_checkout ]] ||
        _contract_case_failure 'Exact install recreated the application checkout.'
    _contract_expect_original_registration 'Exact generation 0 install'
}

_contract_expect_original_registration() {
    local action=$1 index
    for index in "${!contract_definitions[@]}"; do
        cmp -s -- "${contract_definitions[index]}" "$contract_fixture/contract-installed-$index" ||
            _contract_case_failure "$action did not preserve the generation 0 definition at ${contract_definitions[index]}."
    done
}

_contract_expect_installed_generation() {
    local generation=$1 index image tag=$contract_sha
    if ((generation > 0)); then tag+=-$generation; fi
    for index in "${!contract_definitions[@]}"; do
        [[ -f ${contract_definitions[index]} ]] ||
            _contract_case_failure "Missing installed definition at ${contract_definitions[index]}."
        [[ -n ${contract_image_names[index]} ]] || continue
        image=${contract_image_names[index]}:$tag
        grep -Fxq -- "Image=$image" "${contract_definitions[index]}" ||
            _contract_case_failure "Expected registration from $image."
    done
}

_contract_case_failure() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}
