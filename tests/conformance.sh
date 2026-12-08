#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
export fixture_contract=$root/authoring-production-makefiles/contract
sandbox=$(mktemp -d)
trap 'rm -rf -- "$sandbox"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1

git init -qb release "$sandbox/source"
git -C "$sandbox/source" -c user.name=Fixture -c user.email=fixture@example.test commit -qm old --allow-empty
contract_sha=$(git -C "$sandbox/source" rev-parse HEAD)
git -C "$sandbox/source" -c user.name=Fixture -c user.email=fixture@example.test commit -qm tip --allow-empty

cat > "$sandbox/Makefile" <<'MAKE'
ifeq ($(fixture_fault),dry-run)
side_effect := $(shell touch "$$fixture_host/dry-run-mutated")
endif

operations := install uninstall repo-clean members help daemon-reload enable disable start stop restart status logs reset-failed
.PHONY: $(operations) build rebuild
ifneq ($(filter install,$(MAKECMDGOALS)),)
build: install
else
build:
	bash operate build "" "" "$(REBUILD)"
endif
$(operations):
	bash operate $@ "$(COMMIT)" "$(GENERATION)" "$(REBUILD)"
rebuild:
	bash operate rebuild "" "" "" "$(foreach option,COMMIT GENERATION REBUILD,$(if $(filter-out undefined,$(origin $(option))),$(option)))"
MAKE

cat > "$sandbox/operate" <<'OPERATE'
set -euo pipefail
for module in checkout generations quadlet-settings members systemd help; do
    source "$fixture_contract/$module.sh"
done
cd -- "$fixture_host"
entry=parcel.target
members=(parcel-web.service parcel-worker.service parcel-schedule.timer)
names=(localhost/parcel-web localhost/parcel-worker)

log_call() {
    {
        printf '%s' "$1"
        shift
        printf ' %q' "$@"
        printf '\n'
    } >> "$fixture_calls"
}
systemctl() {
    log_call systemctl "$@"
    shift
    case "$1" in
        daemon-reload) ;;
        --no-reload) mkdir -p units/default.target.wants; ln -s "../$entry" "units/default.target.wants/$entry" ;;
        is-enabled)
            if [[ -L units/default.target.wants/$entry ]]; then echo enabled; else echo disabled; return 1; fi ;;
        show)
            if [[ $3 == --property=ActiveState,UnitFileState ]]; then
                state=disabled
                if [[ -L units/default.target.wants/$entry ]]; then state=enabled; fi
                printf 'ActiveState=%s\nUnitFileState=%s\n' "$(cat runtime)" "$state"
            elif [[ -L units/default.target.wants/$entry ]]; then
                printf 'default.target\n'
            fi ;;
        start|restart)
            if [[ $1 == restart && $fixture_operation != restart && $fixture_fault == restart-leaves-failed ]]; then
                echo failed > runtime
            else
                echo active > runtime
            fi ;;
        stop) echo inactive > runtime ;;
        --no-pager) [[ "$(cat runtime)" == active ]] ;;
        reset-failed) ;;
        *) return 64 ;;
    esac
}
journalctl() { log_call journalctl "$@"; }
podman() {
    case "$1 $2" in
        'image exists') [[ -f "images/${3#localhost/}" ]] ;;
        'image inspect') cat "images/${5#localhost/}" ;;
        'tag '*) printf '%s\n' "$2" > "images/${3#localhost/}" ;;
        'untag '*) [[ $(cat "images/${3#localhost/}") == "$2" ]]; rm -- "images/${3#localhost/}" ;;
        'ps --all') ;;
        *) return 64 ;;
    esac
}
build_images() {
    shift
    local tag count
    for tag; do
        read -r count < builds
        echo "$((count + 1))" > builds
        printf '%064x\n' "$((count + 1))" > "images/${tag#localhost/}"
    done
}
prepare() {
    local sha
    contract_clean_source "$fixture_checkout" Parcel
    sha=$(git -C "$fixture_checkout" rev-parse HEAD)
    contract_prepare_images "$sha" "$1" generations podman build_images no "${names[@]}"
}
restart_entry() {
    contract_systemd restart "$entry" native "$fixture_host/units/$entry" "${members[@]}"
}

fixture_operation=$1
action=$fixture_operation
case $action in
    install|rebuild)
        unsafe=${UNSAFE-0} restart=${RESTART-0}
        if [[ $unsafe != 0 && $unsafe != 1 ]]; then
            printf 'UNSAFE must be 0 or 1.\n' >&2
            exit 1
        fi
        if [[ $restart != 0 && $restart != 1 ]]; then
            printf 'RESTART must be 0 or 1.\n' >&2
            exit 1
        fi
        contract_lock lock
        if [[ $unsafe == 0 && $(< runtime) == active && $fixture_fault != unsafe-by-default ]]; then
            printf 'Stop the deployment before %s.\n' "$action" >&2
            exit 1
        fi
        sha=$2 generation=$3 force=${4:-0}
        if [[ $action == rebuild ]]; then
            if [[ ${5// /} ]]; then
                if [[ $fixture_fault == rejected-option-mutates ]]; then touch images/rejected-option; fi
                printf 'rebuild rejects supplied options: %s.\n' "$5" >&2
                exit 1
            fi
            if [[ ! -f units/$entry ]]; then
                printf 'rebuild requires an existing registration.\n' >&2
                exit 1
            fi
            sha=$(sed -nE 's/^# Image=[^:]+:([0-9a-f]{40})(-[0-9]+)? .*/\1/p' "units/$entry" | sort -u)
            [[ $sha =~ ^[0-9a-f]{40}$ ]]
            if [[ $fixture_fault == rebuild-branch-tip ]]; then
                sha=$(git --git-dir="$fixture_remote" rev-parse release)
            fi
            force=1
        fi
        if [[ -n $generation ]]; then
            if ! contract_select_generation "$sha" "$generation" "$force" generations podman "${names[@]}"; then
                if [[ $restart == 1 && $fixture_fault == restart-after-failure ]]; then restart_entry; fi
                exit 1
            fi
        else
            if [[ ! -d $fixture_checkout ]]; then git clone -q "$fixture_remote" "$fixture_checkout"; fi
            git -C "$fixture_checkout" fetch -q --prune origin
            contract_remote_contains "$fixture_checkout" "$sha"
            git -C "$fixture_checkout" checkout -q --detach "$sha"
            prepare "$force"
        fi
        if [[ $restart == 1 && $fixture_fault == restart-before-registration ]]; then restart_entry; fi
        mkdir -p units quadlets
        {
            for index in "${!contract_images[@]}"; do
                id=${contract_image_ids[index]}
                if [[ $action == rebuild && $fixture_fault == rebuild-wrong-pin ]]; then
                    printf -v id '%064d' 999
                fi
                printf '# Image=%s %s\n' "${contract_images[index]}" "$id"
            done
            printf '[Unit]\nDescription=Parcel\n'
        } > "units/$entry"
        printf '[Timer]\nOnCalendar=daily\n' > 'units/parcel-schedule.timer'
        printf '[Container]\nImage=%s\n' "${contract_images[0]}" > 'quadlets/parcel-web.container'
        printf '[Container]\nImage=%s\n' "${contract_images[1]}" > 'quadlets/parcel-worker.container'
        systemctl --user daemon-reload
        if [[ $restart == 1 && $fixture_fault != restart-before-registration ]]; then restart_entry; fi ;;
    uninstall)
        if [[ ${UNSAFE-0} != 0 || ${RESTART-0} != 0 || $(< runtime) == active ]]; then exit 1; fi
        contract_lock lock
        rm -rf -- units quadlets
        systemctl --user daemon-reload ;;
    build) contract_lock lock; prepare "${4:-0}" ;;
    repo-clean) contract_lock lock; rm -rf -- "$fixture_checkout" ;;
    members) contract_members podman "units/$entry" quadlets/*.container units/*.timer ;;
    help)
        contract_help_width width
        for group in Release Service 'Application & Data' Options Development; do
            printf '%s\n' "$group"
            case "$group" in
                Release) contract_help_entry "$width" rebuild 'Build and register the installed source revision' ;;
                Options)
                    contract_help_entry "$width" 'UNSAFE=0|1' 'Permit live changes (default 0)'
                    contract_help_entry "$width" 'RESTART=0|1' 'Restart after success (default 0)' ;;
                Development) contract_help_entry "$width" test 'Check the production Makefile contract' ;;
            esac
        done ;;
    enable|disable)
        contract_lock lock
        contract_systemd "$action" "$entry" native "$fixture_host/units/$entry" "${members[@]}"
        if [[ $action == enable && $fixture_fault == boot-runtime ]]; then echo active > runtime; fi ;;
    *)
        case "$fixture_fault:$action" in
            status-members:status) systemctl --user --no-pager status "$entry" "${members[@]}" ;;
            reset-entry:reset-failed) contract_systemd "$action" "$entry" native "$fixture_host/units/$entry" ;;
            *) contract_systemd "$action" "$entry" native "$fixture_host/units/$entry" "${members[@]}" ;;
        esac ;;
esac
OPERATE

# shellcheck source=../authoring-production-makefiles/contract/conformance.sh
source "$fixture_contract/conformance.sh"
contract_make() {
    printf '%s\n' "$*" >> "$contract_fixture/make.calls"
    make --no-print-directory -C "$project" "$@"
}
contract_snapshot() (
    cd -- "$project"
    find . -printf '%P\t%y\t%m\t%l\n' | LC_ALL=C sort
    find . -type f -exec sha256sum -- {} + | LC_ALL=C sort
)
contract_runtime_state() { cat "$fixture_host/runtime"; }
contract_stored_image_id() { cat -- "$fixture_host/images/${1#localhost/}"; }
contract_boot_state() {
    if [[ -L $fixture_host/units/default.target.wants/parcel.target ]]; then
        echo enabled
    else
        echo disabled
    fi
}

setup_fixture() {
    export fixture_fault=$1
    project=$sandbox/$1/project
    contract_fixture=$sandbox/$1/observations
    contract_checkout=$project/application
    contract_remote=$project/remote.git
    contract_host_log=$sandbox/$1/host.log
    contract_entry=parcel.target
    contract_members=(parcel-web.service parcel-worker.service parcel-schedule.timer)
    export fixture_host=$project/host fixture_calls=$contract_host_log fixture_checkout=$contract_checkout fixture_remote=$contract_remote
    export CONTRACT_QUADLET_CONFIG_DIR=$fixture_host/quadlets
    export CONTRACT_QUADLET_SYSTEM_ROOT=$project/system
    export XDG_RUNTIME_DIR=$project/runtime
    export CONTRACT_QUADLET_PODMAN_MAJOR=6
    contract_definitions=(
        "$fixture_host/quadlets/parcel-web.container"
        "$fixture_host/quadlets/parcel-worker.container"
        "$fixture_host/units/$contract_entry"
        "$fixture_host/units/parcel-schedule.timer"
    )
    contract_image_names=(localhost/parcel-web localhost/parcel-worker '' '')
    mkdir -p -- "$contract_fixture" "$fixture_host/images"
    cp -- "$sandbox/Makefile" "$sandbox/operate" "$project"
    git clone -q --bare "$sandbox/source" "$contract_remote"
    printf 'inactive\n' > "$fixture_host/runtime"
    printf '0\n' > "$fixture_host/builds"
    : > "$contract_host_log"
}

setup_fixture good
contract_conformance
cat > "$sandbox/expected-make.calls" <<EXPECTED
-n install
rebuild RESTART=1
install COMMIT=$contract_sha
build
build REBUILD=1
install COMMIT=$contract_sha
-j build install COMMIT=$contract_sha REBUILD=1
build
repo-clean
install COMMIT=$contract_sha GENERATION=0
members
rebuild COMMIT=$contract_sha
rebuild GENERATION=0
rebuild REBUILD=0
rebuild COMMIT=
rebuild GENERATION=
rebuild REBUILD=
rebuild RESTART=1
rebuild UNSAFE=0 RESTART=0
help
daemon-reload
enable
enable
start
disable
disable
restart
status
logs
reset-failed
uninstall
install COMMIT=$contract_sha GENERATION=0
install COMMIT=$contract_sha GENERATION=0 UNSAFE=0
install COMMIT=$contract_sha GENERATION=0 UNSAFE=1 RESTART=0
rebuild
rebuild UNSAFE=0
rebuild UNSAFE=1 RESTART=0
stop
install COMMIT=$contract_sha GENERATION=0 UNSAFE=2
rebuild UNSAFE=2
install COMMIT=$contract_sha GENERATION=0 UNSAFE=
rebuild UNSAFE=
uninstall UNSAFE=1
install COMMIT=$contract_sha GENERATION=0 RESTART=2
rebuild RESTART=2
install COMMIT=$contract_sha GENERATION=0 RESTART=
rebuild RESTART=
uninstall RESTART=1
install COMMIT=$contract_sha GENERATION=999 RESTART=1
install COMMIT=$contract_sha GENERATION=0 RESTART=1
install COMMIT=$contract_sha GENERATION=0 UNSAFE=1 RESTART=1
stop
rebuild RESTART=1
rebuild UNSAFE=1 RESTART=1
stop
clone
clean
check-contract
image-prune
EXPECTED
diff -u -- <(LC_ALL=C sort "$sandbox/expected-make.calls") <(LC_ALL=C sort "$contract_fixture/make.calls")

expect_rejected() {
    local fault=$1 diagnostic=$2
    setup_fixture "$fault"
    # Earlier host traffic must never satisfy a later target's assertion.
    {
        printf 'systemctl --user --no-pager status parcel.target\n'
        printf 'systemctl --user reset-failed parcel.target parcel-web.service parcel-worker.service parcel-schedule.timer\n'
    } > "$contract_host_log"
    if contract_conformance > "$contract_fixture/failure" 2>&1; then
        printf 'Fixture fault %s was accepted.\n' "$fault" >&2
        exit 1
    fi
    if ! grep -Fq -- "$diagnostic" "$contract_fixture/failure"; then
        cat -- "$contract_fixture/failure" >&2
        exit 1
    fi
}

expect_rejected dry-run 'Dry-run install changed deployment fixture state.'
expect_rejected rejected-option-mutates '(rejected) changed deployment fixture state.'
expect_rejected rebuild-branch-tip 'Rebuild did not recreate the application checkout at the installed source revision.'
expect_rejected rebuild-wrong-pin 'Pinned image ID did not match the stored image for'
expect_rejected boot-runtime 'enable on attempt 1 changed runtime state'
expect_rejected status-members 'status did not make the expected host call'
expect_rejected reset-entry 'reset-failed did not make the expected host call'
expect_rejected unsafe-by-default 'Make accepted a request that should fail: install'
expect_rejected restart-after-failure 'GENERATION=999 RESTART=1 (rejected) changed runtime state.'
expect_rejected restart-before-registration 'Expected restart after the registration reload: install'
expect_rejected restart-leaves-failed 'Expected a running deployment after restart: install'
printf 'Consumer conformance tests passed.\n'
