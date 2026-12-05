# shellcheck shell=bash

contract_lock() {
    local descriptor
    # Keep this descriptor open through any child operations the caller runs.
    exec {descriptor}>>"$1" || return
    flock -x "$descriptor"
}

contract_clear_git_overrides() {
    local variable
    while IFS= read -r variable; do
        unset "$variable"
    done < <(git rev-parse --local-env-vars)
}

contract_checkout_identity() {
    local path=$1 remote=$2 marker=$3 top git_dir origin managed
    [[ -d $path && ! -L $path && -d $path/.git && ! -L $path/.git ]] || return 1
    top=$(git -C "$path" rev-parse --show-toplevel) || return
    git_dir=$(git -C "$path" rev-parse --absolute-git-dir) || return
    origin=$(git -C "$path" config --local --get-all remote.origin.url) || return
    managed=$(git -C "$path" config --local --get "$marker") || return
    [[ $top == "$path" && $git_dir == "$path/.git" && $origin == "$remote" && $managed == true ]]
}

contract_remote_contains() {
    local refs
    refs=$(git -C "$1" for-each-ref --contains "$2" --format='%(refname)' refs/remotes/origin/) || return
    [[ -n $refs ]]
}

contract_publish_checkout() {
    mv -nT -- "$1" "$2" && [[ ! -e $1 && ! -L $1 ]]
}

contract_check_index_flags() {
    local path=$1 prefix=$2 record
    git -C "$path" ls-files -v -z | while IFS= read -r -d '' record; do
        case $record in
            [a-zS]\ *)
                printf 'Cannot verify %s. Clear its Git index flags before continuing.\n' "${prefix}${record:2}" >&2
                exit 1
                ;;
        esac
    done
}

contract_clean_source() {
    local path=$1 label=$2 operation status
    for operation in MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_START rebase-merge rebase-apply sequencer index.lock; do
        if [[ -e $path/.git/$operation || -L $path/.git/$operation ]]; then
            printf '%s has a Git operation in progress (%s). Finish it before continuing.\n' "$label" "$operation" >&2
            return 1
        fi
    done
    status=$(git -C "$path" status --porcelain --untracked-files=all --ignore-submodules=none) || return
    if [[ -n $status ]]; then
        printf '%s has local changes. Save them before continuing:\n%s\n' "$label" "$status" >&2
        return 1
    fi
    contract_check_index_flags "$path" ''
}
