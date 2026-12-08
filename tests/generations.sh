#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
contract=$root/authoring-production-makefiles/contract
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
die() { printf '%s\n' "$*" >&2; exit 1; }
if [[ ! -f $contract/generations.sh ]]; then die 'Shared generation helper is missing'; fi
source "$contract/checkout.sh"
source "$contract/generations.sh"

sha=0123456789abcdef0123456789abcdef01234567
names=(localhost/parcel-php localhost/parcel-caddy localhost/parcel-ssr)
state=$fixture/generations
mkdir "$fixture/images"
echo 0 > "$fixture/build-count"
printf '%s\n' "${names[@]/%/:$sha}" > "$fixture/installed"
cp "$fixture/installed" "$fixture/prior-install"

fake_pod() {
    local ref path
    case "$1 $2" in
        'image exists')
            [[ $3 != "${store_error_ref:-}" ]] || return 2
            [[ -f $fixture/images/${3#localhost/} ]]
            ;;
        'image inspect')
            [[ $5 != "${inspect_error_ref:-}" ]] || return "${inspect_error_status:-1}"
            cat "$fixture/images/${5#localhost/}"
            ;;
        'tag '*)
            ref=${3#localhost/}
            path=$fixture/images/$ref
            printf '%s\n' "$2" > "$path"
            if [[ -f $fixture/interrupt && $ref == parcel-caddy:* ]]; then
                rm "$fixture/interrupt"
                kill -KILL "$BASHPID"
            fi
            ;;
        'untag '*)
            path=$fixture/images/${3#localhost/}
            [[ $(cat "$path") == "$2" ]] || return 64
            rm -- "$path"
            ;;
        *) return 64 ;;
    esac
}

build() {
    shift
    local tag count
    for tag in "$@"; do
        if [[ -f $fixture/fail-build && $tag == localhost/parcel-caddy:* ]]; then return 43; fi
        read -r count < "$fixture/build-count"
        printf '%s\n' "$((count + 1))" > "$fixture/build-count"
        printf '%s %s\n' "$count" "${setting:-initial}" | sha256sum | cut -d ' ' -f 1 > "$fixture/images/${tag#localhost/}"
    done
}

run() (
    contract_lock "$fixture/lock"
    contract_prepare_images "$sha" "$1" "$state" fake_pod build "${2:-no}" "${names[@]}" || return
    printf 'selected %s\n' "${contract_images[@]}"
    printf 'recipe=%s\n' "${contract_record_recipe:-}"
)

run_exact() (
    cd -- "$fixture"
    git() { touch "$fixture/git-called"; return 64; }
    contract_lock "$fixture/lock"
    contract_select_generation "$1" "$2" "$3" "$state" fake_pod "${names[@]}" || return
    printf 'selected %s\n' "${contract_images[@]}"
    printf 'recipe=%s\n' "$contract_record_recipe"
)

selected() {
    local name tag=$1 output=$2
    local -a expected=()
    for name in "${names[@]}"; do expected+=("selected $name:$tag"); done
    diff -u <(printf '%s\n' "${expected[@]}") <(grep '^selected ' "$output")
}

reject_exact() {
    local diagnostic=$1
    shift
    if run_exact "$@" > "$fixture/out" 2>&1; then die "Accepted exact selection $*"; fi
    grep -Fq -- "$diagnostic" "$fixture/out" || {
        cat "$fixture/out" >&2
        die "Expected exact selection to report $diagnostic"
    }
}

run 1 > "$fixture/out"
selected "$sha" "$fixture/out"
[[ $(cat "$fixture/build-count") == 3 ]]
setting=changed run 0 > "$fixture/out"
selected "$sha" "$fixture/out"
[[ $(cat "$fixture/build-count") == 3 ]]

run 1 > "$fixture/a" &
a=$!
run 1 > "$fixture/b" &
b=$!
wait "$a"
wait "$b"
[[ $(cat "$fixture/build-count") == 9 ]]
diff -u <(printf 'selected %s:%s-1\nselected %s:%s-2\n' "${names[0]}" "$sha" "${names[0]}" "$sha") \
    <(sed -n "/^selected localhost\/parcel-php:/p" "$fixture/a" "$fixture/b" | sort)

touch "$fixture/fail-build"
if run 1 > "$fixture/out"; then die 'Second-image failure was ignored'; fi
rm "$fixture/fail-build"
run 0 > "$fixture/out"
selected "$sha-2" "$fixture/out"
[[ ! -e $fixture/images/parcel-php:$sha-3 ]]

touch "$fixture/interrupt"
if run 1 > "$fixture/out"; then die 'Expected interrupted tag publication'; fi
[[ -f $fixture/images/parcel-php:$sha-3 && -f $fixture/images/parcel-caddy:$sha-3 ]]
run 0 > "$fixture/out"
selected "$sha-2" "$fixture/out"
[[ ! -e $fixture/images/parcel-php:$sha-3 && ! -e $fixture/images/parcel-caddy:$sha-3 ]]

for generation in {3..10}; do
    run 1 > "$fixture/out"
    selected "$sha-$generation" "$fixture/out"
done
run 0 > "$fixture/out"
selected "$sha-10" "$fixture/out"
cmp "$fixture/prior-install" "$fixture/installed"

printf '%064d\n' 1 > "$fixture/images/parcel-caddy:$sha-10"
if run 0 > "$fixture/out" 2>&1; then die 'Accepted a replaced image'; fi
grep -F "localhost/parcel-caddy:$sha-10" "$fixture/out"
grep -F 'make build REBUILD=1' "$fixture/out"
run 1 > "$fixture/out"
selected "$sha-11" "$fixture/out"
cp -- "$state/$sha/11" "$fixture/generation-11"
rm "$fixture/images/parcel-php:$sha-11"
count=$(cat "$fixture/build-count")
cp -- "$fixture/images/parcel-caddy:$sha-11" "$fixture/image-11"
printf '%064d\n' 1 > "$fixture/images/parcel-caddy:$sha-11"
if run 0 > "$fixture/out" 2>&1; then die 'A missing image masked an image ID mismatch'; fi
grep -Fq "Image ID mismatch for localhost/parcel-caddy:$sha-11" "$fixture/out"
grep -Fq 'make build REBUILD=1' "$fixture/out"
mv -- "$fixture/image-11" "$fixture/images/parcel-caddy:$sha-11"

status=0
store_error_ref=localhost/parcel-ssr:$sha-11 run 0 > "$fixture/out" 2>&1 || status=$?
[[ $status == 2 ]] || die "Image-store status was $status, expected 2"
grep -Fq "Could not check for local image localhost/parcel-ssr:$sha-11" "$fixture/out"

for inspect_error_status in 1 79; do
    expected=$inspect_error_status
    if ((expected == 1)); then expected=125; fi
    status=0
    inspect_error_ref=localhost/parcel-ssr:$sha-11 run 0 > "$fixture/out" 2>&1 || status=$?
    [[ $status == "$expected" ]] || die "Image inspection status was $status, expected $expected"
    grep -Fq "Could not read the ID of local image localhost/parcel-ssr:$sha-11" "$fixture/out"
done
[[ ! -e $state/$sha/12 && $(cat "$fixture/build-count") == "$count" ]]

recipe=ab818d8d82195569ebc7ff457c1b79a850afbac61702eb909d94f817d5db8049
changed_recipe=0877FDD752338E41BF3AEE50E06E866746C81BEE6374481E9128659509A4ED9B
contract_recipe_revision=$recipe run 0 > "$fixture/out"
selected "$sha-12" "$fixture/out"
grep -Fq "Generation 11 for $sha is missing local images." "$fixture/out"
cmp -- "$fixture/generation-11" "$state/$sha/11"
[[ ! -e $state/$sha/11.pruned && ! -e $fixture/images/parcel-php:$sha-11 ]]
head -n 1 "$state/$sha/12" > "$fixture/header"
diff -u <(printf '%s\t12\t%s\n' "$sha" "$recipe") "$fixture/header"
grep -Fxq "recipe=$recipe" "$fixture/out"
contract_recipe_revision=$changed_recipe run 0 > "$fixture/out"
selected "$sha-12" "$fixture/out"
grep -Fxq "recipe=$recipe" "$fixture/out"
run 0 > "$fixture/out"
grep -Fxq "recipe=$recipe" "$fixture/out"

count=$(cat "$fixture/build-count")
run_exact "${sha^^}" 0 0 > "$fixture/out"
selected "$sha" "$fixture/out"
grep -Fxq 'recipe=' "$fixture/out"
run_exact "$sha" 12 0 > "$fixture/out"
selected "$sha-12" "$fixture/out"
grep -Fxq "recipe=$recipe" "$fixture/out"
reject_exact 'full COMMIT SHA' 0123456 12 0
reject_exact 'non-negative GENERATION' "$sha" -1 0
reject_exact 'non-negative GENERATION' "$sha" 012 0
reject_exact 'REBUILD=0' "$sha" 12 1
reject_exact 'Expected a local generation record' "$sha" 99 0
reject_exact "Image ID mismatch for localhost/parcel-caddy:$sha-10" "$sha" 10 0
reject_exact "Missing local image localhost/parcel-php:$sha-11" "$sha" 11 0
[[ ! -e $fixture/git-called && $(cat "$fixture/build-count") == "$count" ]]

record=$state/$sha/12
cp -- "$record" "$fixture/prior-record"
cp -- "$record" "$record.pruned"
run_exact "$sha" 12 0 > "$fixture/out"
selected "$sha-12" "$fixture/out"
cmp -- "$record" "$record.pruned"
[[ ! $record -ef $record.pruned ]]
rm -- "$record.pruned"
ln -s -- "$record" "$record.pruned"
run_exact "$sha" 12 0 > "$fixture/out"
selected "$sha-12" "$fixture/out"
rm -- "$record.pruned"
ln -T -- "$record" "$record.pruned"
reject_exact 'was pruned and is unavailable for exact rollback' "$sha" 12 0

mv -- "$fixture/images/parcel-php:$sha-12" "$fixture/pruned-php"
cp -- "$fixture/images/parcel-caddy:$sha-12" "$fixture/pruned-caddy"
printf '%064d\n' 1 > "$fixture/images/parcel-caddy:$sha-12"
if run 0 > "$fixture/out" 2>&1; then die 'A legacy prune marker masked an image ID mismatch'; fi
grep -Fq "Image ID mismatch for localhost/parcel-caddy:$sha-12" "$fixture/out"
mv -- "$fixture/pruned-caddy" "$fixture/images/parcel-caddy:$sha-12"
status=0
store_error_ref=localhost/parcel-ssr:$sha-12 run 0 > "$fixture/out" 2>&1 || status=$?
[[ $status == 2 ]] || die "A legacy prune marker masked image-store status 2 (got $status)"
status=0
inspect_error_ref=localhost/parcel-ssr:$sha-12 inspect_error_status=79 run 0 > "$fixture/out" 2>&1 || status=$?
[[ $status == 79 ]] || die "A legacy prune marker masked image inspection status 79 (got $status)"
[[ ! -e $state/$sha/13 && $(cat "$fixture/build-count") == "$count" ]]

mv -- "$fixture/pruned-php" "$fixture/images/parcel-php:$sha-12"
run 0 > "$fixture/out"
selected "$sha-13" "$fixture/out"
grep -Fq "Generation 12 for $sha was pruned." "$fixture/out"
grep -Fxq 'recipe=' "$fixture/out"
cmp -- "$fixture/prior-record" "$record"
[[ $record -ef $record.pruned ]]

touch "$fixture/interrupt"
if contract_recipe_revision=$recipe run 1 > "$fixture/out"; then die 'Expected interrupted publication with a recipe digest'; fi
[[ -f $fixture/images/parcel-php:$sha-14 && -f $fixture/images/parcel-caddy:$sha-14 ]]
run 0 > "$fixture/out"
selected "$sha-13" "$fixture/out"
[[ ! -e $fixture/images/parcel-php:$sha-14 && ! -e $fixture/images/parcel-caddy:$sha-14 ]]
[[ ! -e $state/$sha/14 ]]

count=$(cat "$fixture/build-count")
if contract_recipe_revision=short run 1 > "$fixture/out" 2>&1; then die 'Published an invalid recipe digest'; fi
grep -Fq '64-hex recipe digest' "$fixture/out"
[[ $(cat "$fixture/build-count") == "$count" ]]
invalid_state=$fixture/invalid-state
mkdir -p -- "$invalid_state/$sha"
for invalid_recipe in short "$recipe"$'\t'extra; do
    {
        printf '%s\t12\t%s\n' "$sha" "$invalid_recipe"
        tail -n +2 "$record"
    } > "$invalid_state/$sha/12"
    state=$invalid_state reject_exact 'Invalid image generation record' "$sha" 12 0
done

# A rejected record must preserve all outputs from the previous complete read.
contract_read_generation "$record" "$sha" 12 "${names[@]}"
[[ $contract_record_recipe == "$recipe" ]]

{
    printf '%s\t12\t%s\n' "$sha" "$changed_recipe"
    printf '%s:%s-12\t%064d\n' "${names[0]}" "$sha" 99
    printf '%s:%s-12\t%s\n' "${names[1]}" "$sha" invalid
    tail -n 1 "$record"
} > "$invalid_state/$sha/12"
if contract_read_generation "$invalid_state/$sha/12" "$sha" 12 "${names[@]}" 2> "$fixture/out"; then
    die 'Accepted an invalid second image row'
fi
grep -Fq 'Invalid image generation record' "$fixture/out"
{
    printf '%s\t12\t%s\n' "$sha" "$contract_record_recipe"
    for index in "${!contract_images[@]}"; do
        printf '%s\t%s\n' "${contract_images[index]}" "${contract_image_ids[index]}"
    done
} > "$fixture/selected-record"
diff -u "$record" "$fixture/selected-record"
[[ ${#contract_image_ids[@]} == ${#names[@]} ]]

# A pre-existing legacy bare tag is adopted only for an opted-in single image.
state=$fixture/legacy-state
names=(localhost/legacy)
printf '%064d\n' 5 > "$fixture/images/legacy:$sha"
count=$(cat "$fixture/build-count")
if run 0 > "$fixture/out" 2>&1; then die 'Adopted an untracked tag without legacy opt-in'; fi
contract_recipe_revision=$recipe run 0 yes > "$fixture/out"
selected "$sha" "$fixture/out"
grep -Fxq 'recipe=' "$fixture/out"
[[ $(cat "$fixture/build-count") == "$count" ]]
printf '%064d\n' 6 > "$fixture/images/legacy:$sha"
if run 0 yes > "$fixture/out" 2>&1; then die 'Re-adopted a replaced legacy tag'; fi

echo 'Shared generation tests passed.'
