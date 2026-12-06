# shellcheck shell=bash

# Run this against a fresh, stopped, disposable deployment.
#
# - contract_make ARGS... invokes GNU Make in the consumer deployment checkout.
# - contract_fixture names a writable directory for assertion artifacts.
# - contract_checkout names the initially absent application checkout.
# - contract_remote names a local Git remote that the suite can rename.
# - contract_sha is a published pin that differs from the release branch tip.
# - contract_definitions and contract_image_names are parallel arrays of
#   installed definition paths and image names without tags. Use an empty name
#   for a definition without an Image= line. Rebuilds in the fixture must
#   produce distinct image IDs.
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
# - contract_runtime_state prints the runtime state of the managed units.
#
# The observation functions must leave the fixture state unchanged.
contract_conformance() (
    local index action unit headings output=$contract_fixture/contract-output
    local -a units=("$contract_entry" "${contract_members[@]}") journal_args=()

    cp -- "$contract_host_log" "$contract_fixture/contract-host-before" || exit
    contract_snapshot > "$contract_fixture/contract-before" || exit
    contract_make -n install > "$output" || _contract_case_failure 'Dry-run install failed.'
    _contract_expect_unchanged_state 'Dry-run install'
    cmp -s -- "$contract_host_log" "$contract_fixture/contract-host-before" ||
        _contract_case_failure 'Dry-run install contacted the user manager or journal.'
    [[ ! -e $contract_checkout && ! -L $contract_checkout ]] ||
        _contract_case_failure 'Dry-run install created the application checkout.'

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
    contract_make repo-clean || _contract_case_failure 'Cleanup failed.'
    [[ ! -e $contract_checkout && ! -L $contract_checkout ]] ||
        _contract_case_failure 'Cleanup left the application checkout.'
    _contract_with_offline_remote _contract_exact_install || exit

    _contract_check_prune_preview "$output"
    _contract_check_members "$output" "${units[@]}"
    contract_make help > "$output" || _contract_case_failure 'Help failed.'
    headings=$(sed -nE 's/^[[:space:]]*(Release|Service|Application & Data|Options|Development):?[[:space:]]*$/\1/p' "$output") || exit
    [[ $headings == $'Release\nService\nApplication & Data\nOptions\nDevelopment' ]] ||
        _contract_case_failure 'Help did not print the five groups in order.'

    _contract_check_host_call daemon-reload systemctl --user daemon-reload
    _contract_check_boot_policy enable enabled
    _contract_check_host_call start systemctl --user start "$contract_entry"
    _contract_check_boot_policy disable disabled
    _contract_check_host_call restart systemctl --user restart "$contract_entry"
    _contract_check_host_call status systemctl --user status "$contract_entry"
    for unit in "${units[@]}"; do journal_args+=(--unit "$unit"); done
    _contract_check_host_call logs journalctl --user --no-pager -n 100 --follow "${journal_args[@]}"
    _contract_check_host_call reset-failed systemctl --user reset-failed "${units[@]}"
    _contract_check_host_call stop systemctl --user stop "$contract_entry"

    for action in clone clean check-contract; do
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

_contract_check_prune_preview() {
    local output=$1 name generation
    contract_snapshot > "$contract_fixture/contract-before" || exit
    contract_make image-prune DRY_RUN=1 > "$output" || _contract_case_failure 'Image prune preview failed.'
    _contract_expect_unchanged_state 'Image prune preview'
    for generation in 1 2; do
        for name in "${contract_image_names[@]}"; do
            [[ -n $name ]] || continue
            grep -Fqw -- "$name:$contract_sha-$generation" "$output" ||
                _contract_case_failure "Prune preview omitted $name:$contract_sha-$generation."
        done
        grep -Eq "COMMIT=$contract_sha GENERATION=$generation([[:space:]]|$)" "$output" ||
            _contract_case_failure "Prune preview omitted the exact rollback for generation $generation."
    done
    if grep -Eq "COMMIT=$contract_sha GENERATION=([3-9]|[1-9][0-9]+)([[:space:]]|$)" "$output"; then
        _contract_case_failure 'Parallel build and install produced an unexpected extra generation.'
    fi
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
    local action=$1 expected=$2 runtime before attempt boot current
    runtime=$(contract_runtime_state) || exit
    for attempt in 1 2; do
        before=$(wc -l < "$contract_host_log") || exit
        contract_make "$action" || _contract_case_failure "Make target $action failed on attempt $attempt."
        boot=$(contract_boot_state) || exit
        [[ $boot == "$expected" ]] ||
            _contract_case_failure "$action did not leave boot policy $expected on attempt $attempt."
        current=$(contract_runtime_state) || exit
        [[ $current == "$runtime" ]] ||
            _contract_case_failure "$action changed runtime state on attempt $attempt."
        if tail -n "+$((before + 1))" "$contract_host_log" |
            grep -Eq '^systemctl (.* )?(--now|start|stop|restart|try-restart|reload-or-restart|reload-or-try-restart|kill|isolate)( |$)'; then
            _contract_case_failure "$action requested a runtime change on attempt $attempt."
        fi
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
