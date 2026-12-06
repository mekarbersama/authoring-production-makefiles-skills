# shellcheck shell=bash

_contract_prune_read_records() {
    local root=$1 directory sha file generation index id key
    local -n refs_by_name=$2 generations_by_id=$3
    shift 3

    if [[ ! -e $root && ! -L $root ]]; then return 0; fi
    if [[ ! -d $root || -L $root || ! -r $root || ! -x $root ]]; then
        printf 'Expected a readable generation directory at %s.\n' "$root" >&2
        return 1
    fi
    for directory in "$root"/*; do
        sha=${directory##*/}
        [[ $sha =~ ^[0-9a-f]{40}$ ]] || continue
        [[ -d $directory && ! -L $directory && -r $directory && -x $directory ]] || {
            printf 'Expected a readable generation directory at %s.\n' "$directory" >&2
            return 1
        }
        for file in "$directory"/*; do
            generation=${file##*/}
            [[ $generation =~ ^(0|[1-9][0-9]{0,17})$ ]] || continue
            contract_read_generation "$file" "$sha" "$generation" "$@" || return
            key=$sha/$generation
            for index in "${!contract_images[@]}"; do
                id=${contract_image_ids[index]}
                refs_by_name[${contract_images[index]}]=$id
                if [[ " ${generations_by_id[$id]-}" != *" $key "* ]]; then
                    generations_by_id[$id]+="$key "
                fi
            done
        done
    done
}

_contract_prune_plan() (
    set -o pipefail
    set +f
    unset GLOBIGNORE
    shopt -u failglob dotglob nocaseglob
    shopt -s nullglob
    local root=$1 pod=$2 registered=$3 listing id refs ref
    shift 3
    local -a tags=()
    local -A recorded_refs=() generations=() protected=() attached=()
    _contract_prune_read_records "$root" recorded_refs generations "$@" || return

    listing=$("$registered") || return
    refs=$("$pod" ps --all --external --no-trunc --format '{{.ImageID}}') || return
    while read -r id; do
        [[ -n $id ]] || continue
        id=${id#sha256:}
        [[ $id =~ ^[0-9a-f]{64}$ ]] || {
            printf 'Could not read registered or container image ID %s.\n' "$id" >&2
            return 1
        }
        protected[$id]=1
    done <<< "$listing"$'\n'"$refs"

    listing=$("$pod" images --all --no-trunc --filter readonly=false \
        --format '{{.ID}}{{range .RepoTags}} {{.}}{{end}}') || return
    while read -r id refs; do
        [[ -n $id ]] || continue
        id=${id#sha256:}
        [[ $id =~ ^[0-9a-f]{64}$ ]] || {
            printf 'Could not read local image ID %s.\n' "$id" >&2
            return 1
        }
        [[ ${generations[$id]+recorded} && ! ${protected[$id]+protected} ]] || continue
        attached[$id]+=
        read -r -a tags <<< "$refs"
        for ref in "${tags[@]}"; do
            if [[ ${recorded_refs[$ref]-} != "$id" ]]; then
                protected[$id]=1
                break
            fi
            attached[$id]+="$ref "
        done
    done <<< "$listing"

    for id in "${!attached[@]}"; do
        [[ ! ${protected[$id]+protected} ]] || continue
        read -r -a tags <<< "${attached[$id]}"
        refs=
        if ((${#tags[@]})); then
            refs=$(printf '%s\n' "${tags[@]}" | LC_ALL=C sort -u | paste -sd ' ') || return
        fi
        printf '%s|%s|%s\n' "$id" "$refs" "${generations[$id]% }"
    done | LC_ALL=C sort
)

# Call under the deployment mutation lock before build, install, or live prune.
# The journal holds the image ID and only the tags attached when pruning began.
# The immutable records determine which exact rollbacks need prune markers.
contract_reconcile_image_prune() (
    set +f
    unset GLOBIGNORE
    shopt -u failglob dotglob nocaseglob
    shopt -s nullglob
    local root=$1 journal=$2 pod=$3 id ref actual status key
    shift 3
    local -a rows=() detached=() releases=()
    local -A recorded_refs=() generations=()
    if [[ ! -e $journal && ! -L $journal ]]; then return 0; fi
    if [[ ! -f $journal || -L $journal ]] || ! mapfile -t rows < "$journal"; then
        printf 'Could not read image prune journal at %s.\n' "$journal" >&2
        return 1
    fi
    id=${rows[0]-}
    _contract_prune_read_records "$root" recorded_refs generations "$@" || return
    if [[ ! $id =~ ^[0-9a-f]{64}$ || ! ${generations[$id]+recorded} ]]; then
        printf 'Image prune journal does not match the generation records at %s.\n' "$journal" >&2
        return 1
    fi
    for ref in "${rows[@]:1}"; do
        if [[ -z $ref || ${recorded_refs[$ref]-} != "$id" ]]; then
            printf 'Image prune journal has an unrecorded tag at %s: %s.\n' "$journal" "$ref" >&2
            return 1
        fi
    done

    if "$pod" image exists "$id"; then
        for ref in "${rows[@]:1}"; do
            if actual=$(contract_image_id "$pod" "$ref"); then
                if [[ $actual != "$id" ]]; then
                    printf 'Image tag %s changed during prune. Resolve the conflict before retrying.\n' "$ref" >&2
                    return 1
                fi
            else
                status=$?
                ((status == 1)) || return "$status"
                detached+=("$ref")
            fi
        done
        for ref in "${detached[@]}"; do "$pod" tag "$id" "$ref" || return; done
    else
        status=$?
        if ((status != 1)); then
            printf 'Could not check for pruned image sha256:%s (Podman exit status %s).\n' "$id" "$status" >&2
            return "$status"
        fi
        read -r -a releases <<< "${generations[$id]}"
        for key in "${releases[@]}"; do contract_mark_generation_pruned "$root/$key" || return; done
    fi
    rm -- "$journal"
)

_contract_prune_changed() {
    printf 'The image prune candidates changed. Preview the updated list and retry.\n' >&2
    return 1
}

_contract_remove_prune_candidate() {
    local root=$1 journal=$2 pod=$3 registered=$4 id=$5 refs=$6 releases=$7
    shift 7
    local staged current remaining actual status=0
    local -a tags=()
    read -r -a tags <<< "$refs"
    staged=$(mktemp "$journal.XXXXXXXX") || return
    if ! printf '%s\n' "$id" "${tags[@]}" > "$staged" || ! ln -T -- "$staged" "$journal"; then
        rm -f -- "$staged"
        return 1
    fi
    rm -- "$staged" || return

    # Keep one tag so Podman can remove by ID without forcing removal.
    # Recheck the store after detaching tags, before asking Podman to delete.
    if ((${#tags[@]} > 1)); then
        if "$pod" untag "$id" "${tags[@]:1}"; then
            remaining=${tags[0]}
            if current=$(_contract_prune_plan "$root" "$pod" "$registered" "$@"); then
                if [[ $'\n'$current$'\n' != *$'\n'"$id|$remaining|$releases"$'\n'* ]]; then
                    _contract_prune_changed || status=$?
                fi
            else
                status=$?
            fi
        else
            status=$?
        fi
    fi
    if ((status == 0 && ${#tags[@]})); then
        if ! actual=$(contract_image_id "$pod" "${tags[0]}") || [[ $actual != "$id" ]]; then
            _contract_prune_changed || status=$?
        fi
    fi
    if ((status == 0)); then
        "$pod" image rm --no-prune "$id" || status=$?
        if ((status == 0)) && "$pod" image exists "$id"; then
            printf 'Podman did not remove image sha256:%s.\n' "$id" >&2
            status=1
        fi
    fi
    contract_reconcile_image_prune "$root" "$journal" "$pod" "$@" || return
    return "$status"
}

contract_confirm_image_prune() {
    local application=$1 answer
    [[ -t 0 && -t 1 ]] || {
        printf 'Run image-prune from an interactive terminal.\n' >&2
        return 1
    }
    printf 'Type %s to confirm image-prune: ' "$application" >&2
    if ! IFS= read -r answer || [[ $answer != "$application" ]]; then
        printf 'Image prune cancelled.\n' >&2
        return 1
    fi
}

# The caller checks local Podman and registration ownership and holds the
# deployment mutation lock for live pruning. Put the journal in a private
# state directory. REGISTERED is called without arguments on each check and
# prints full image IDs, one per line, including those from the stopped
# registration's inventory and freshly resolved container Image= references.
# An empty registration prints nothing. CONFIRM receives APPLICATION and must
# succeed only after interactive typed consent.
contract_prune_images() {
    local dry_run=$1 root=$2 journal=$3 pod=$4 application=$5 confirm=$6 registered=$7
    shift 7
    local plan current id refs releases key sha generation
    local -a keys=()
    local -A affected=()
    [[ ( $dry_run == 0 || $dry_run == 1 ) && $# -gt 0 ]] || {
        printf 'Set DRY_RUN to 0 or 1 and supply the release image names.\n' >&2
        return 1
    }
    if [[ $dry_run == 0 ]]; then
        contract_reconcile_image_prune "$root" "$journal" "$pod" "$@" || return
    fi
    plan=$(_contract_prune_plan "$root" "$pod" "$registered" "$@") || return
    if [[ -z $plan ]]; then
        printf 'No unused release images to prune.\n'
        return
    fi
    while IFS='|' read -r id refs releases; do
        printf 'Would remove sha256:%s%s\n' "$id" "${refs:+ $refs}"
        read -r -a keys <<< "$releases"
        for key in "${keys[@]}"; do
            if ! contract_generation_is_pruned "$root/$key"; then affected[$key]=1; fi
        done
    done <<< "$plan"
    if ((${#affected[@]})); then
        printf '%s\n' "${!affected[@]}" | LC_ALL=C sort | while IFS=/ read -r sha generation; do
            printf 'Exact rollback would be unavailable for COMMIT=%s GENERATION=%s\n' "$sha" "$generation"
        done
    fi
    if [[ $dry_run == 1 ]]; then return 0; fi
    "$confirm" "$application" || return
    current=$(_contract_prune_plan "$root" "$pod" "$registered" "$@") || return
    if [[ $current != "$plan" ]]; then
        _contract_prune_changed
        return
    fi
    while IFS='|' read -r id refs releases; do
        if [[ -z $current ]]; then
            current=$(_contract_prune_plan "$root" "$pod" "$registered" "$@") || return
        fi
        if [[ $'\n'$current$'\n' != *$'\n'"$id|$refs|$releases"$'\n'* ]]; then
            _contract_prune_changed
            return
        fi
        _contract_remove_prune_candidate "$root" "$journal" "$pod" "$registered" \
            "$id" "$refs" "$releases" "$@" || return
        current=
    done <<< "$plan"
}
