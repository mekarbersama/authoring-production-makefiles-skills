#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
contract=$root/authoring-production-makefiles/contract
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
die() { printf '%s\n' "$*" >&2; exit 1; }
if [[ ! -f $contract/systemd.sh ]]; then die 'Shared systemd helper is missing'; fi
source "$contract/checkout.sh"
source "$contract/systemd.sh"

quadlet=$fixture/parcel.container
boot=$quadlet.d/90-production-boot.conf
printf '[Container]\nImage=localhost/parcel:test\n' > "$quadlet"
entry=parcel.service
mechanism=quadlet
definition=$quadlet
members=()
native_unit=$fixture/native/parcel.target
native_link=$fixture/native/default.target.wants/parcel.target
operator_link=$fixture/native/department.target.wants/parcel.target
mkdir -p -- "${native_link%/*}" "${operator_link%/*}"
printf '[Install]\nWantedBy=default.target\n' > "$native_unit"
touch "$fixture/unrelated.failed"

systemctl() {
    printf '%s\n' "$*" >> "$fixture/systemctl"
    [[ $1 == --user ]] || return 64
    shift
    case "$1" in
        daemon-reload)
            [[ $# == 1 ]] || return 64
            if [[ -f $fixture/fail-reload ]]; then
                rm "$fixture/fail-reload"
                return 1
            fi
            ;;
        --no-reload)
            case "$*" in
                '--no-reload enable parcel.target'|'--no-reload add-wants default.target parcel.target')
                    ln -sfn ../parcel.target "$native_link"
                    ;;
                '--no-reload disable parcel.target')
                    # systemctl disable removes operator-created links too.
                    rm -f "$native_link" "$operator_link"
                    ;;
                *) return 64 ;;
            esac
            ;;
        is-enabled)
            [[ $2 == parcel.target ]] || return 64
            if [[ -L $native_link || -L $operator_link ]]; then echo enabled; else echo disabled; return 1; fi
            ;;
        show)
            [[ $2 == parcel.service || $2 == parcel.target ]] || return 64
            if [[ $2 == parcel.service && ( -f $boot || -f $quadlet.d/operator.conf ) ]] ||
                [[ $2 == parcel.target && -L $native_link ]]; then
                echo default.target
            fi
            if [[ $2 == parcel.target && -L $operator_link ]]; then echo department.target; fi
            ;;
        start|restart)
            [[ $# == 2 && $2 == "$entry" ]] || return 64
            touch "$fixture/active"
            if [[ $1 == restart && $2 == parcel.target ]]; then
                touch "$fixture/web-restarted" "$fixture/worker-restarted" "$fixture/timer-active"
            fi
            ;;
        stop)
            [[ $# == 2 && $2 == "$entry" ]] || return 64
            rm -f -- "$fixture/active"
            ;;
        reset-failed)
            shift
            [[ "$*" == "$entry${members[*]:+ ${members[*]}}" ]] || return 64
            for unit in "$@"; do rm -f -- "$fixture/$unit.failed"; done
            ;;
        --no-pager) [[ "$*" == "--no-pager status $entry" ]] ;;
        *) return 64 ;;
    esac
}

journalctl() {
    printf '%s\n' "$*" >> "$fixture/journalctl"
}

run() (
    contract_lock "$fixture/lock"
    contract_systemd "$1" "$entry" "$mechanism" "$definition" "${members[@]}"
)

run enable
grep -Fx '# Managed by the production Makefile boot policy' "$boot"
grep -Fx '[Install]' "$boot"
grep -Fx 'WantedBy=default.target' "$boot"
cp "$boot" "$fixture/policy"
run enable
cmp "$boot" "$fixture/policy"
[[ ! -f $fixture/active ]]
touch "$fixture/active"
touch "$fixture/fail-reload"
if run disable > "$fixture/output" 2>&1; then die 'Ignored failed reload'; fi
grep -F 'systemctl --user daemon-reload' "$fixture/output"
cmp "$boot" "$fixture/policy"
[[ -f $fixture/active ]]

run disable
run disable
[[ ! -e $boot && -f $fixture/active ]]
touch "$fixture/fail-reload"
if run enable > "$fixture/output" 2>&1; then die 'Ignored failed enable reload'; fi
grep -F 'systemctl --user daemon-reload' "$fixture/output"
[[ ! -e $boot && -f $fixture/active ]]

printf '[Install]\nWantedBy=default.target\n' > "$quadlet.d/operator.conf"
if run disable > "$fixture/output" 2>&1; then die 'Reported success with operator boot policy'; fi
grep -F default.target "$fixture/output"
grep -Fx 'WantedBy=default.target' "$quadlet.d/operator.conf"
printf '# operator file\n' > "$boot"
if run enable > "$fixture/output" 2>&1; then die 'Claimed operator-owned drop-in'; fi
grep -Fx '# operator file' "$boot"
rm "$boot"
run start
[[ -f $fixture/active ]]
run stop
[[ ! -f $fixture/active ]]
run restart
[[ -f $fixture/active ]]
run status
run logs
[[ $(< "$fixture/journalctl") == '--user --no-pager -n 100 --follow --unit parcel.service' ]]
: > "$fixture/parcel.service.failed"
run reset-failed
[[ ! -f $fixture/parcel.service.failed && -f $fixture/unrelated.failed ]]
run stop
[[ ! -f $fixture/active ]]

entry=parcel.target
mechanism=native
definition=$native_unit
members=(
    parcel-web.service parcel-worker.service parcel-schedule.timer
    parcel-schedule.service parcel-release-check.service
)
run start
[[ -f $fixture/active ]]
run stop
[[ ! -f $fixture/active ]]
run enable
run enable
[[ -L $native_link && ! -f $fixture/active ]]
touch "$fixture/fail-reload"
if run disable > "$fixture/output" 2>&1; then die 'Ignored native target reload failure'; fi
[[ -L $native_link ]]
grep -F 'systemctl --user daemon-reload' "$fixture/output"
run restart
[[ -f $fixture/active && -f $fixture/web-restarted && -f $fixture/worker-restarted && -f $fixture/timer-active ]]
[[ ! -f $fixture/parcel-schedule.service.started ]]
run disable
run disable
[[ ! -L $native_link && -f $fixture/active ]]
ln -s ../parcel.target "$operator_link"
if run disable > "$fixture/output" 2>&1; then die 'Ignored operator native startup policy'; fi
[[ -L $operator_link && ! -e $native_link && -f $fixture/active ]]
grep -F 'department.target' "$fixture/output"
touch "$fixture/fail-reload"
if run disable > "$fixture/output" 2>&1; then die 'Ignored failed reload with operator policy'; fi
[[ $(readlink "$operator_link") == ../parcel.target && ! -e $native_link ]]
grep -F 'systemctl --user daemon-reload' "$fixture/output"
touch "$fixture/fail-reload"
if run enable > "$fixture/output" 2>&1; then die 'Ignored native target enable reload failure'; fi
[[ $(readlink "$operator_link") == ../parcel.target && ! -e $native_link && -f $fixture/active ]]
grep -F 'systemctl --user daemon-reload' "$fixture/output"
run enable
touch "$fixture/fail-reload"
if run disable > "$fixture/output" 2>&1; then die 'Ignored failed reload with both boot links'; fi
[[ $(readlink "$operator_link") == ../parcel.target && -L $native_link ]]
if run disable > "$fixture/output" 2>&1; then die 'Ignored operator policy after dropping default enablement'; fi
[[ -L $operator_link && ! -e $native_link ]]
run status
: > "$fixture/journalctl"
run logs
expected_logs=(
    --user --no-pager -n 100 --follow
    --unit parcel.target --unit parcel-web.service --unit parcel-worker.service
    --unit parcel-schedule.timer --unit parcel-schedule.service --unit parcel-release-check.service
)
[[ $(< "$fixture/journalctl") == "${expected_logs[*]}" ]]
for unit in parcel.target "${members[@]}"; do touch "$fixture/$unit.failed"; done
run reset-failed
for unit in parcel.target "${members[@]}"; do
    [[ ! -e $fixture/$unit.failed ]] || die "Failure state was not reset for $unit"
done
[[ -f $fixture/unrelated.failed ]]
: > "$fixture/systemctl"
run daemon-reload
[[ $(< "$fixture/systemctl") == '--user daemon-reload' ]]
echo 'Shared systemd tests passed.'
