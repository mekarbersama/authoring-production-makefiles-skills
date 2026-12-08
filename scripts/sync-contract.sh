#!/usr/bin/env bash
set -euo pipefail

die() {
    printf '%s\n' "$*" >&2
    exit 1
}

check=0
if [[ ${1-} == --check ]]; then
    check=1
    shift
fi
[[ $# == 2 ]] || die "Usage: $0 [--check] REVISION CONSUMER_PATH"

canonical=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd -P)
revision=$(git -C "$canonical" rev-parse --verify --end-of-options "$1^{commit}")
consumer=$(cd -- "$2" && pwd -P)
[[ "$consumer" != "$canonical" ]] || die "Specify a consumer checkout."
vendor="$consumer/scripts/production-contract"
[[ ! -L "$consumer/scripts" && ! -L "$vendor" ]] || die "Refusing a symlink in $vendor."
prefix=authoring-production-makefiles/contract

stage=$(mktemp -d)
trap 'rm -rf -- "$stage"' EXIT
git -C "$canonical" show "$revision:$prefix/files" > "$stage/files"
mapfile -t files < "$stage/files"
(("${#files[@]}" > 0)) || die "The contract file list is empty."
declare -A seen=()
for file in "${files[@]}"; do
    [[ "$file" =~ ^[a-z][a-z0-9-]*\.sh$ && ! ${seen[$file]+listed} ]] ||
        die "Invalid or duplicate contract file: $file"
    seen[$file]=1
    mode=$(git -C "$canonical" ls-tree "$revision" -- "$prefix/$file")
    [[ "$mode" == '100644 blob '* || "$mode" == '100755 blob '* ]] ||
        die "Expected a regular file in $revision: $prefix/$file"
    git -C "$canonical" show "$revision:$prefix/$file" > "$stage/$file"
done
printf '%s\n' "$revision" > "$stage/PIN"
(cd -- "$stage" && sha256sum -- PIN "${files[@]}" > SHA256SUMS)

manifest="$vendor/SHA256SUMS"
retired=()
if [[ -f "$manifest" && ! -L "$manifest" ]]; then
    checksum_entry='^[[:xdigit:]]{64} [ *]([a-z][a-z0-9-]*\.sh)$'
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ $checksum_entry ]]; then
            file=${BASH_REMATCH[1]}
            if [[ ! ${seen[$file]+listed} ]]; then
                retired+=("$file")
            fi
        fi
    done < "$manifest"
fi

if ((check)); then
    for file in "${retired[@]}"; do
        [[ ! -e "$vendor/$file" && ! -L "$vendor/$file" ]] ||
            die "Retired contract file at $vendor/$file. Run $0 $revision with this consumer path."
    done
    for file in PIN SHA256SUMS "${files[@]}"; do
        [[ -f "$vendor/$file" && ! -L "$vendor/$file" ]] &&
            cmp -s -- "$stage/$file" "$vendor/$file" ||
            die "Contract drift at $vendor/$file. Run $0 $revision with this consumer path."
    done
    exit
fi

mkdir -p -- "$vendor"
for file in "${files[@]}" PIN SHA256SUMS; do
    [[ ! -L "$vendor/$file" && ( ! -e "$vendor/$file" || -f "$vendor/$file" ) ]] ||
        die "Refusing to replace a non-regular file: $vendor/$file"
done
for file in "${retired[@]}"; do
    [[ ! -L "$vendor/$file" && ( ! -e "$vendor/$file" || -f "$vendor/$file" ) ]] ||
        die "Refusing to remove a non-regular file: $vendor/$file"
done
for file in "${retired[@]}"; do
    rm -f -- "$vendor/$file"
done
for file in "${files[@]}" PIN SHA256SUMS; do
    if ! cmp -s -- "$stage/$file" "$vendor/$file"; then
        install -m 0644 -T -- "$stage/$file" "$vendor/$file"
    fi
done
