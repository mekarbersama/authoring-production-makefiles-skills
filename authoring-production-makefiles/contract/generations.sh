# shellcheck shell=bash

contract_image_id() {
    local pod=$1 ref=$2 status id
    if "$pod" image exists "$ref"; then
        if id=$("$pod" image inspect --format '{{.Id}}' "$ref"); then
            id=${id#sha256:}
            if [[ $id =~ ^[0-9a-f]{64}$ ]]; then
                printf '%s\n' "$id"
                return
            fi
            status=125
        else
            status=$?
            if ((status == 1)); then status=125; fi
        fi
        printf 'Could not read the ID of local image %s.\n' "$ref" >&2
        return "$status"
    else
        status=$?
        if ((status != 1)); then
            printf 'Could not check for local image %s (Podman exit status %s).\n' "$ref" "$status" >&2
        fi
        return "$status"
    fi
}

# The first line holds the source SHA, generation, and optional recipe digest.
# Each following line holds a reference and image ID in the configured order.
# All fields are tab separated.
_contract_read_generation() {
    local record=$1 sha=$2 generation=$3 ref id index tag header recipe=
    shift 3
    local -a names=("$@") rows refs=() ids=()
    tag=$sha
    if ((generation > 0)); then tag+=-$generation; fi
    [[ -f $record && ! -L $record ]] || {
        printf 'Expected a local generation record at %s.\n' "$record" >&2
        return 1
    }
    mapfile -t rows < "$record" || return
    header=$sha$'\t'$generation
    if [[ ${rows[0]-} == "$header"$'\t'* ]]; then
        recipe=${rows[0]#"$header"$'\t'}
        if [[ $recipe =~ ^[[:xdigit:]]{64}$ ]]; then header+=$'\t'$recipe; fi
    fi
    if [[ ${rows[0]-} == "$header" && ${#rows[@]} == $((${#names[@]} + 1)) ]]; then
        for index in "${!names[@]}"; do
            IFS=$'\t' read -r ref id <<< "${rows[index + 1]}"
            if [[ $ref != "${names[index]}:$tag" || ! $id =~ ^[0-9a-f]{64}$ ]]; then
                break
            fi
            refs+=("$ref")
            ids+=("$id")
        done
        if [[ ${#refs[@]} == "${#names[@]}" ]]; then
            contract_images=("${refs[@]}")
            contract_image_ids=("${ids[@]}")
            contract_record_recipe=$recipe
            return 0
        fi
    fi
    printf 'Invalid image generation record at %s.\n' "$record" >&2
    return 1
}

_contract_valid_generation() {
    [[ $1 =~ ^(0|[1-9][0-9]{0,17})$ ]]
}

# Read a local record without querying the image store. Callers supply the
# configured image names in deployment order. Publish the outputs on success.
contract_read_generation() {
    if [[ $# -lt 4 || ! $2 =~ ^[0-9a-f]{40}$ ]] || ! _contract_valid_generation "$3"; then
        printf 'Provide a full source revision, a non-negative generation, and the release image names.\n' >&2
        return 1
    fi
    _contract_read_generation "$@"
}

# When a caller supplies a missing flag, keep checking the other images for
# hard errors and set the flag if any image was absent.
_contract_verify_generation() {
    local pod=$1 missing_flag=${2:-} ref actual index status
    for index in "${!contract_images[@]}"; do
        ref=${contract_images[index]}
        if actual=$(contract_image_id "$pod" "$ref"); then
            if [[ $actual == "${contract_image_ids[index]}" ]]; then continue; fi
            printf 'Image ID mismatch for %s. Run make build REBUILD=1 with the selected checkout.\n' "$ref" >&2
            return 1
        else
            status=$?
            if ((status == 1)); then
                if [[ -n $missing_flag ]]; then
                    printf -v "$missing_flag" '%s' 1
                    continue
                fi
                printf 'Missing local image %s. Run make build REBUILD=1 with the selected checkout.\n' "$ref" >&2
            fi
            return "$status"
        fi
    done
}

contract_generation_is_pruned() {
    local record=$1
    [[ -f $record && ! -L $record && ! -L $record.pruned && $record -ef $record.pruned ]]
}

# Select the exact locally recorded release. The caller holds the deployment
# lock and can register the verified images without an application checkout.
contract_select_generation() {
    local sha=$1 generation=$2 rebuild=$3 state=$4 pod=$5 record
    shift 5
    [[ $sha =~ ^[[:xdigit:]]{40}$ ]] || {
        printf 'Exact release selection requires a full COMMIT SHA.\n' >&2
        return 1
    }
    if [[ $rebuild != 0 ]] || ! _contract_valid_generation "$generation"; then
        printf 'Use a non-negative GENERATION with REBUILD=0.\n' >&2
        return 1
    fi
    sha=${sha,,}
    record=$state/$sha/$generation
    if contract_generation_is_pruned "$record"; then
        printf 'Generation %s for %s was pruned and is unavailable for exact rollback.\n' "$generation" "$sha" >&2
        return 1
    fi
    contract_read_generation "$record" "$sha" "$generation" "$@" || return
    _contract_verify_generation "$pod"
}

_contract_remove_pending_tags() {
    local pod=$1 ref expected=$2 actual status
    shift 2
    for ref in "$@"; do
        if actual=$(contract_image_id "$pod" "$ref"); then
            if [[ -n $expected && $actual != "$expected" ]]; then
                printf 'Interrupted publication found a different image at %s. Resolve that tag before retrying.\n' "$ref" >&2
                return 1
            fi
            "$pod" untag "$actual" "$ref" || return
        else
            status=$?
            ((status == 1)) || return "$status"
        fi
    done
}

_contract_recover_generation() {
    local directory=$1 pending=$2 sha=$3 pod=$4 generation index name
    shift 4
    local -a names=("$@") temporary=()
    for name in "${names[@]}"; do temporary+=("$name:build-${pending##*.}"); done

    if [[ -f $pending/publishing ]]; then
        IFS=$'\t' read -r _ generation _ < "$pending/publishing" || return
        _contract_valid_generation "$generation" || return 1
        if [[ ! $pending/publishing -ef $directory/$generation ]]; then
            if [[ -e $directory/$generation || -L $directory/$generation ]]; then
                printf 'Conflicting generation record at %s.\n' "$directory/$generation" >&2
                return 1
            fi
            _contract_read_generation "$pending/publishing" "$sha" "$generation" "${names[@]}" || return
            for index in "${!contract_images[@]}"; do
                _contract_remove_pending_tags "$pod" "${contract_image_ids[index]}" "${contract_images[index]}" || return
            done
        fi
    fi

    _contract_remove_pending_tags "$pod" '' "${temporary[@]}" || return
    rm -rf -- "$pending"
}

# Caller holds the deployment mutation lock. BUILD receives a private working
# directory followed by one temporary reference per image, in the given order.
# POD names a function or executable that invokes the application's Podman.
# Set contract_recipe_revision to record the recipe digest for a new build.
# On success, contract_images and contract_image_ids contain the verified
# ordered release images, with their provenance in contract_record_recipe.
contract_prepare_images() {
    local sha=$1 rebuild=$2 state=$3 pod=$4 build=$5 legacy=$6
    shift 6
    local -a names=("$@") refs=() temporary=() ids=()
    local directory="$state/$sha" name path pending generation index ref id status
    local latest=-1 missing=0 tag recipe=${contract_recipe_revision:-}
    local -A seen=()
    [[ $sha =~ ^[0-9a-f]{40}$ && ( $rebuild == 0 || $rebuild == 1 ) && ${#names[@]} -gt 0 ]] || {
        printf 'Select a full commit SHA and use REBUILD=0 or REBUILD=1.\n' >&2
        return 1
    }
    if [[ -n $recipe && ! $recipe =~ ^[[:xdigit:]]{64}$ ]]; then
        printf 'Provide a 64-hex recipe digest in contract_recipe_revision.\n' >&2
        return 1
    fi
    for name in "${names[@]}"; do
        [[ $name =~ ^localhost/[a-z0-9]+([._-][a-z0-9]+)*$ && ! ${seen[$name]+duplicate} ]] || {
            printf 'Invalid or duplicate local image name: %s.\n' "$name" >&2
            return 1
        }
        seen[$name]=1
    done
    mkdir -p -m 0700 -- "$directory" || return

    for pending in "$directory"/pending.*; do
        [[ -d $pending ]] || continue
        _contract_recover_generation "$directory" "$pending" "$sha" "$pod" "${names[@]}" || return
    done
    for path in "$directory"/*; do
        generation=${path##*/}
        _contract_valid_generation "$generation" || continue
        if ((generation > latest)); then latest=$generation; fi
    done

    if ((latest < 0)) && [[ $legacy == yes && ${#names[@]} == 1 ]]; then
        ref=${names[0]}:$sha
        if id=$(contract_image_id "$pod" "$ref"); then
            path=$(mktemp "$directory/.adopt.XXXXXXXX") || return
            printf '%s\t0\n%s\t%s\n' "$sha" "$ref" "$id" > "$path" || return
            ln -T -- "$path" "$directory/0" || return
            rm -- "$path" || return
            latest=0
        else
            status=$?
            ((status == 1)) || return "$status"
        fi
    fi
    if ((latest >= 0 && rebuild == 0)); then
        path=$directory/$latest
        if contract_generation_is_pruned "$path"; then
            printf 'Generation %s for %s was pruned. Building a new generation.\n' "$latest" "$sha"
        else
            _contract_read_generation "$path" "$sha" "$latest" "${names[@]}" || return
            _contract_verify_generation "$pod" missing || return
            if ((missing == 0)); then
                printf 'Reused %s\n' "${contract_images[@]}"
                return
            fi
            printf 'Generation %s for %s is missing local images. Building a new generation.\n' "$latest" "$sha"
        fi
    fi

    generation=$((latest + 1))
    if ((generation > 999999999999999999)); then
        printf 'No more generation numbers are available for %s.\n' "$sha" >&2
        return 1
    fi
    tag=$sha
    if ((generation > 0)); then tag+=-$generation; fi
    for name in "${names[@]}"; do
        ref=$name:$tag
        if contract_image_id "$pod" "$ref" >/dev/null; then
            printf 'Unrecorded image %s already exists. Move that tag aside before retrying.\n' "$ref" >&2
            return 1
        else
            status=$?
            ((status == 1)) || return "$status"
        fi
        refs+=("$ref")
    done

    pending=$(mktemp -d "$directory/pending.XXXXXXXX") || return
    for name in "${names[@]}"; do temporary+=("$name:build-${pending##*.}"); done
    "$build" "$pending" "${temporary[@]}" || return

    for ref in "${temporary[@]}"; do
        if id=$(contract_image_id "$pod" "$ref"); then
            ids+=("$id")
        else
            status=$?
            if ((status == 1)); then printf 'Build did not produce %s.\n' "$ref" >&2; fi
            return "$status"
        fi
    done

    # A complete publication intent exists before any final tag is written.
    # The hard link atomically commits the exact record and cannot overwrite
    # any generation that appeared while the recipe was running.
    {
        printf '%s\t%s' "$sha" "$generation"
        if [[ -n $recipe ]]; then printf '\t%s' "$recipe"; fi
        printf '\n'
        for index in "${!refs[@]}"; do printf '%s\t%s\n' "${refs[index]}" "${ids[index]}"; done
    } > "$pending/record" || return
    mv -T -- "$pending/record" "$pending/publishing" || return
    for index in "${!refs[@]}"; do
        "$pod" tag "${ids[index]}" "${refs[index]}" || return
    done
    contract_images=("${refs[@]}")
    contract_image_ids=("${ids[@]}")
    _contract_verify_generation "$pod" || return
    ln -T -- "$pending/publishing" "$directory/$generation" || return
    _contract_recover_generation "$directory" "$pending" "$sha" "$pod" "${names[@]}" || return
    contract_record_recipe=$recipe
    printf 'Built %s\n' "${contract_images[@]}"
}
