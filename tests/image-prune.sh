#!/usr/bin/env bash
set -euo pipefail

contract=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/../authoring-production-makefiles/contract" && pwd)
# shellcheck source=../authoring-production-makefiles/contract/generations.sh
source "$contract/generations.sh"

fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export PRUNE_FIXTURE=$fixture
export PATH="$fixture:$PATH"
state=$fixture/generations
journal=$fixture/prune-image.pending
sha=0123456789012345678901234567890123456789
name=localhost/parcel
registered=$(printf '%064d' 1)
stopped=$(printf '%064d' 2)
external=$(printf '%064d' 3)
foreign=$(printf '%064d' 4)
candidate=$(printf '%064d' 5)
untagged=$(printf '%064d' 6)
mkdir -p -- "$state/$sha" "$fixture/images"
printf '%s\n' "$registered" > "$fixture/registered"
printf '%s\n' "$stopped" "sha256:$external" > "$fixture/containers"

record() {
    local generation=$1 id=$2 tag=$sha
    if ((generation)); then tag+=-$generation; fi
    printf '%s\t%s\n%s:%s\t%s\n' "$sha" "$generation" "$name" "$tag" "$id" > "$state/$sha/$generation"
}

record 0 "$registered"
record 1 "$stopped"
record 2 "$external"
record 3 "$foreign"
record 4 "$candidate"
record 5 "$candidate"
record 6 "$untagged"
printf '%s\n' "$name:$sha" > "$fixture/images/$registered"
printf '%s\n' "$name:$sha-1" > "$fixture/images/$stopped"
printf '%s\n' "$name:$sha-2" > "$fixture/images/$external"
printf '%s\n' "$name:$sha-3" localhost/debug:latest > "$fixture/images/$foreign"
printf '%s\n' "$name:$sha-5" "$name:$sha-4" > "$fixture/images/$candidate"
touch "$fixture/images/$untagged"

cat > "$fixture/podman" <<'PODMAN'
#!/usr/bin/env bash
set -euo pipefail
printf '%s\n' "$*" >> "$PRUNE_FIXTURE/podman.log"
lookup() {
    local ref=$1 file
    for file in "$PRUNE_FIXTURE/images/"*; do
        [[ -f $file ]] || continue
        if [[ ${file##*/} == "$ref" ]] || grep -Fxq -- "$ref" "$file"; then
            printf '%s\n' "$file"
            return
        fi
    done
    return 1
}

case "$*" in
    'ps --all --external --no-trunc --format {{.ImageID}}')
        cat -- "$PRUNE_FIXTURE/containers"
        ;;
    'images --all --no-trunc --filter readonly=false --format {{.ID}}{{range .RepoTags}} {{.}}{{end}}')
        for file in "$PRUNE_FIXTURE/images/"*; do
            [[ -f $file ]] || continue
            printf '%s' "${file##*/}"
            while IFS= read -r tag; do printf ' %s' "$tag"; done < "$file"
            printf '\n'
        done
        if [[ -n ${PRUNE_STALE_LIST_ID:-} ]]; then
            count=0
            if [[ -e $PRUNE_FIXTURE/list-count ]]; then read -r count < "$PRUNE_FIXTURE/list-count"; fi
            printf '%s\n' "$((count + 1))" > "$PRUNE_FIXTURE/list-count"
            if ((count == 1)); then
                printf '%s\n' localhost/new:tag >> "$PRUNE_FIXTURE/images/$PRUNE_STALE_LIST_ID"
            fi
        fi
        ;;
    'image exists '*)
        if [[ ${PRUNE_STORE_ERROR:-0} == 1 ]]; then exit 125; fi
        lookup "$3" >/dev/null
        ;;
    'image inspect --format {{.Id}} '*)
        file=$(lookup "$5") || exit
        printf 'sha256:%s\n' "${file##*/}"
        ;;
    'untag '*)
        file=$(lookup "$2") || exit
        shift 2
        for tag; do
            grep -Fxq -- "$tag" "$file"
            if grep -Fxv -- "$tag" "$file" > "$file.next"; then :; fi
            mv -T -- "$file.next" "$file"
        done
        if [[ ${PRUNE_INTERRUPT:-} == untag ]]; then kill -KILL "$PPID"; fi
        if [[ ${PRUNE_UNTAG_RACE:-0} == 1 ]]; then printf '%s\n' localhost/new:tag >> "$file"; fi
        ;;
    'tag '*)
        file=$(lookup "$2") || exit
        printf '%s\n' "$3" >> "$file"
        if [[ ${PRUNE_INTERRUPT:-} == guard && $3 == localhost/contract-prune:prune-* ]]; then
            kill -KILL "$PPID"
        fi
        ;;
    'image rm --no-prune '*)
        file=$(lookup "$4") || exit
        if [[ ${PRUNE_RM_RACE_ID:-} == "${file##*/}" ]]; then
            printf '%s\n' localhost/new:tag >> "$file"
        fi
        if (( $(wc -l < "$file") > 1 )); then exit 65; fi
        rm -- "$file"
        if [[ ${PRUNE_INTERRUPT:-} == rm ]]; then kill -KILL "$PPID"; fi
        ;;
    *) printf 'Unexpected Podman command: %s\n' "$*" >&2; exit 64 ;;
esac
PODMAN
chmod +x -- "$fixture/podman"

registered_ids() { cat -- "$fixture/registered"; }
reject_confirmation() { printf 'Preview must skip confirmation.\n' >&2; return 1; }

# shellcheck source=../authoring-production-makefiles/contract/image-prune.sh
source "$contract/image-prune.sh"
contract_prune_images 1 "$state" "$journal" podman parcel reject_confirmation registered_ids "$name" > "$fixture/preview"
printf '%s\n' \
    "Would remove sha256:$candidate $name:$sha-4 $name:$sha-5" \
    "Would remove sha256:$untagged" \
    "Exact rollback would be unavailable for COMMIT=$sha GENERATION=4" \
    "Exact rollback would be unavailable for COMMIT=$sha GENERATION=5" \
    "Exact rollback would be unavailable for COMMIT=$sha GENERATION=6" > "$fixture/expected"
diff -u -- "$fixture/expected" "$fixture/preview"
[[ ! -e $journal && ! -e $state/$sha/4.pruned && -f $fixture/images/$candidate ]]
run_prune() {
    contract_prune_images 0 "$state" "$journal" podman parcel "$1" registered_ids "$name"
}
if run_prune contract_confirm_image_prune < /dev/null > "$fixture/live" 2> "$fixture/error"; then
    printf 'Live pruning accepted a noninteractive confirmation.\n' >&2
    exit 1
fi
grep -Fq 'Run image-prune from an interactive terminal.' "$fixture/error"

export PRUNE_CONTRACT_DIR=$contract
cat > "$fixture/confirm-prune" <<'CONFIRM'
#!/usr/bin/env bash
set -eu
source "$PRUNE_CONTRACT_DIR/image-prune.sh"
contract_confirm_image_prune parcel
CONFIRM
chmod +x -- "$fixture/confirm-prune"
if printf 'other\n' | script -qefc '"$PRUNE_FIXTURE/confirm-prune"' /dev/null > "$fixture/confirmation"; then
    printf 'Live pruning accepted the wrong application name.\n' >&2
    exit 1
fi
grep -Fq 'Image prune cancelled.' "$fixture/confirmation"
printf 'parcel\n' | script -qefc '"$PRUNE_FIXTURE/confirm-prune"' /dev/null > "$fixture/confirmation"
grep -Fq 'Type parcel to confirm image-prune: ' "$fixture/confirmation"

registration_changes() {
    [[ $1 == parcel ]] || return
    printf '%s\n' "$candidate" >> "$fixture/registered"
}
if run_prune registration_changes > "$fixture/live" 2> "$fixture/error"; then
    printf 'Live pruning accepted a changed plan.\n' >&2
    exit 1
fi
grep -Fq 'The image prune candidates changed' "$fixture/error"
[[ ! -e $journal && ! -e $state/$sha/4.pruned && -f $fixture/images/$candidate ]]
printf '%s\n' "$registered" > "$fixture/registered"

confirm_typed_name() { [[ $1 == parcel ]]; }
run_prune confirm_typed_name > "$fixture/live"
[[ ! -e $journal && ! -e $fixture/images/$candidate && ! -e $fixture/images/$untagged ]]
[[ $state/$sha/4 -ef $state/$sha/4.pruned && $state/$sha/5 -ef $state/$sha/5.pruned ]]
[[ $state/$sha/6 -ef $state/$sha/6.pruned ]]
for protected in "$registered" "$stopped" "$external" "$foreign"; do
    [[ -f $fixture/images/$protected ]]
done
grep -Fxq "untag $candidate $name:$sha-5" "$fixture/podman.log"
if grep -q -- '--force' "$fixture/podman.log"; then exit 1; fi
reconcile_prune() {
    contract_reconcile_image_prune "$state" "$journal" podman "$name"
}

interrupted=$(printf '%064d' 7)
record 7 "$interrupted"
record 8 "$interrupted"
record 9 "$interrupted"
printf '%s\n' "$name:$sha-7" "$name:$sha-8" > "$fixture/images/$interrupted"

if PRUNE_UNTAG_RACE=1 run_prune confirm_typed_name > "$fixture/live" 2> "$fixture/error"; then
    printf 'Live prune removed an image with a concurrently attached foreign tag.\n' >&2
    exit 1
fi
grep -Fq 'The image prune candidates changed' "$fixture/error"
grep -Fxq 'localhost/new:tag' "$fixture/images/$interrupted"
grep -Fxq "$name:$sha-8" "$fixture/images/$interrupted"
[[ ! -e $journal && ! -e $state/$sha/7.pruned ]]
printf '%s\n' "$name:$sha-7" "$name:$sha-8" > "$fixture/images/$interrupted"

if {
    (export PRUNE_INTERRUPT=untag; run_prune confirm_typed_name) > "$fixture/live" 2> "$fixture/error"
} 2> "$fixture/interrupt"; then
    printf 'Interrupted prune returned success.\n' >&2
    exit 1
fi
[[ -f $journal && ! -e $state/$sha/7.pruned ]]
[[ $(< "$fixture/images/$interrupted") == "$name:$sha-7" ]]
contract_prune_images 1 "$state" "$journal" podman parcel reject_confirmation registered_ids "$name" > "$fixture/preview"
[[ -f $journal && $(< "$fixture/images/$interrupted") == "$name:$sha-7" ]]
if PRUNE_STORE_ERROR=1 reconcile_prune 2> "$fixture/error"; then
    printf 'Reconciliation ignored a Podman store error.\n' >&2
    exit 1
fi
grep -Fq 'Podman exit status 125' "$fixture/error"
[[ -f $journal && ! -e $state/$sha/7.pruned ]]
reconcile_prune
[[ ! -e $journal && ! -e $state/$sha/7.pruned ]]
grep -Fxq "$name:$sha-8" "$fixture/images/$interrupted"
if grep -Fxq "$name:$sha-9" "$fixture/images/$interrupted"; then exit 1; fi

if {
    (export PRUNE_INTERRUPT=rm; run_prune confirm_typed_name) > "$fixture/live" 2> "$fixture/error"
} 2> "$fixture/interrupt"; then
    printf 'Interrupted prune returned success.\n' >&2
    exit 1
fi
[[ -f $journal && ! -e $fixture/images/$interrupted && ! -e $state/$sha/7.pruned ]]
reconcile_prune
reconcile_prune
[[ ! -e $journal ]]
for generation in 7 8 9; do
    [[ $state/$sha/$generation -ef $state/$sha/$generation.pruned ]]
done
last_candidate=$(printf '%064d' 8)
record 10 "$last_candidate"
touch "$fixture/images/$last_candidate"
if PRUNE_STALE_LIST_ID=$last_candidate run_prune confirm_typed_name > "$fixture/live" 2> "$fixture/error"; then
    printf 'Live prune trusted a stale inventory for an untagged image.\n' >&2
    exit 1
fi
grep -Fq 'The image prune candidates changed' "$fixture/error"
[[ $(< "$fixture/images/$last_candidate") == localhost/new:tag ]]
[[ ! -e $journal && ! -e $state/$sha/10.pruned ]]
if grep -Fxq "image rm --no-prune $last_candidate" "$fixture/podman.log"; then
    printf 'Live prune requested removal after the inventory changed.\n' >&2
    exit 1
fi

: > "$fixture/images/$last_candidate"
if PRUNE_RM_RACE_ID=$last_candidate run_prune confirm_typed_name > "$fixture/live" 2> "$fixture/error"; then
    printf 'Live prune removed an untagged image that acquired a tag at removal.\n' >&2
    exit 1
fi
[[ $(< "$fixture/images/$last_candidate") == localhost/new:tag ]]
[[ ! -e $journal && ! -e $state/$sha/10.pruned ]]

: > "$fixture/images/$last_candidate"
if {
    (export PRUNE_INTERRUPT=guard; run_prune confirm_typed_name) > "$fixture/live" 2> "$fixture/error"
} 2> "$fixture/interrupt"; then
    printf 'Pruning an untagged image returned success after interruption.\n' >&2
    exit 1
fi
[[ -f $journal && -s $fixture/images/$last_candidate ]]
reconcile_prune
reconcile_prune
[[ -f $fixture/images/$last_candidate && ! -s $fixture/images/$last_candidate ]]
[[ ! -e $journal && ! -e $state/$sha/10.pruned ]]
run_prune confirm_typed_name > "$fixture/live"
[[ ! -e $fixture/images/$last_candidate && ! -e $journal ]]
[[ $state/$sha/10 -ef $state/$sha/10.pruned ]]

printf 'Image prune tests passed.\n'
