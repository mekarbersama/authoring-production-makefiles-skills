# shellcheck shell=bash

# A consumer supplies contract_make (using its disposable fixture), the fixture
# paths below, and unit definitions corresponding to the ordered image names.
contract_conformance() {
    local path index image before action
    contract_make -n install > "$contract_fixture/dry-run"
    [[ ! -e $contract_checkout ]] || _contract_case_failure 'Dry-run install selected source.'

    contract_make install "COMMIT=$contract_sha"
    [[ $(git -C "$contract_checkout" rev-parse HEAD) == "$contract_sha" ]] ||
        _contract_case_failure 'Install did not select the published pin.'
    for index in "${!contract_definitions[@]}"; do
        path=${contract_definitions[index]}
        image=${contract_image_names[index]}:$contract_sha
        grep -Fxq "Image=$image" "$path" || _contract_case_failure "First install did not use $image."
        cp -- "$path" "$contract_fixture/contract-installed-$index"
    done

    mv -- "$contract_remote" "$contract_remote.offline"
    contract_make build
    contract_make build REBUILD=1
    for index in "${!contract_definitions[@]}"; do
        cmp -- "${contract_definitions[index]}" "$contract_fixture/contract-installed-$index" ||
            _contract_case_failure 'Offline prebuild changed the installed definition.'
    done
    mv -- "$contract_remote.offline" "$contract_remote"

    contract_make install "COMMIT=$contract_sha"
    _contract_expect_installed_generation 1
    contract_make -j build install "COMMIT=$contract_sha" REBUILD=1
    _contract_expect_installed_generation 2
    contract_make clean
    [[ ! -e $contract_checkout ]] || _contract_case_failure 'Cleanup left the selected source.'

    before=$(wc -l < "$contract_host_log")
    contract_make daemon-reload
    for action in enable enable disable disable; do contract_make "$action"; done
    if tail -n "+$((before + 1))" "$contract_host_log" |
        grep -E '^systemctl .*([[:space:]]--now([[:space:]]|$)| (start|stop|restart) )'; then
        _contract_case_failure 'Boot policy changed runtime state.'
    fi
    contract_make restart status logs reset-failed stop
    grep -Fxq "systemctl --user restart $contract_entry" "$contract_host_log" ||
        _contract_case_failure 'Restart did not use the application entry unit.'
    grep -Fxq "systemctl --user reset-failed $contract_entry${contract_members[*]:+ ${contract_members[*]}}" "$contract_host_log" ||
        _contract_case_failure 'Reset-failed did not explicitly name every application unit.'
    printf 'Public production contract passed for %s.\n' "$contract_entry"
}

_contract_expect_installed_generation() {
    local generation=$1 index image
    for index in "${!contract_definitions[@]}"; do
        image=${contract_image_names[index]}:$contract_sha-$generation
        grep -Fxq "Image=$image" "${contract_definitions[index]}" ||
            _contract_case_failure "Expected registration from $image."
    done
}

_contract_case_failure() {
    printf 'FAIL: %s\n' "$*" >&2
    exit 1
}
