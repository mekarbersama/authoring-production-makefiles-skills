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
touch "$fixture/unrelated.failed"

systemctl() {
    printf '%s\n' "$*" >> "$fixture/systemctl"
    [[ $1 == --user ]] || return 64
    shift
    case "$1" in
        daemon-reload)
            if [[ -f $fixture/fail-reload ]]; then
                rm "$fixture/fail-reload"
                return 1
            fi
            ;;
        --no-reload)
            [[ $# == 3 && $3 == parcel.target ]] || return 64
            case "$2" in
                enable) touch "$fixture/target-enabled" ;;
                disable) rm -f "$fixture/target-enabled" ;;
                *) return 64 ;;
            esac
            ;;
        is-enabled)
            [[ $2 == parcel.target ]] || return 64
            if [[ -f $fixture/target-enabled ]]; then echo enabled; else echo disabled; return 1; fi
            ;;
        show)
            [[ $2 == parcel.service || $2 == parcel.target ]] || return 64
            if [[ $2 == parcel.service && ( -f $boot || -f $quadlet.d/operator.conf ) ]] ||
                [[ $2 == parcel.target && -f $fixture/target-enabled ]]; then
                echo default.target
            fi
            ;;
        restart)
            [[ $# == 2 && $2 == "$entry" ]] || return 64
            touch "$fixture/active"
            if [[ $2 == parcel.target ]]; then
                touch "$fixture/web-restarted" "$fixture/worker-restarted" "$fixture/timer-active"
            fi
            ;;
        reset-failed)
            shift
            [[ "$*" == "$entry${members[*]:+ ${members[*]}}" ]] || return 64
            for unit in "$@"; do rm -f -- "$fixture/$unit.failed"; done
            ;;
        --no-pager) [[ "$*" == "--no-pager status $entry${members[*]:+ ${members[*]}}" ]] ;;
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
: > "$fixture/parcel.service.failed"
run reset-failed
[[ ! -f $fixture/parcel.service.failed && -f $fixture/unrelated.failed ]]

entry=parcel.target
mechanism=native
definition=''
members=(parcel-web.service parcel-worker.service parcel-schedule.timer parcel-schedule.service)
rm "$fixture/active"
run enable
run enable
[[ -f $fixture/target-enabled && ! -f $fixture/active ]]
touch "$fixture/fail-reload"
if run disable > "$fixture/output" 2>&1; then die 'Ignored native target reload failure'; fi
[[ -f $fixture/target-enabled ]]
grep -F 'systemctl --user daemon-reload' "$fixture/output"
run restart
[[ -f $fixture/active && -f $fixture/web-restarted && -f $fixture/worker-restarted && -f $fixture/timer-active ]]
[[ ! -f $fixture/parcel-schedule.service.started ]]
run disable
run disable
[[ ! -f $fixture/target-enabled && -f $fixture/active ]]
touch "$fixture/parcel-schedule.service.failed"
run status
run logs
grep -F -- '--unit parcel-schedule.service' "$fixture/journalctl"
run reset-failed
[[ ! -f $fixture/parcel-schedule.service.failed && -f $fixture/unrelated.failed ]]
run daemon-reload
echo 'Shared systemd tests passed.'
