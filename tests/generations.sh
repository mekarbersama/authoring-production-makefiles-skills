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
            [[ ! -e $fixture/store-error ]] || return 125
            [[ -f $fixture/images/${3#localhost/} ]]
            ;;
        'image inspect')
            [[ ! -e $fixture/inspect-error ]] || return 1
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
)

selected() {
    local name tag=$1 output=$2
    local -a expected=()
    for name in "${names[@]}"; do expected+=("selected $name:$tag"); done
    diff -u <(printf '%s\n' "${expected[@]}") <(grep '^selected ' "$output")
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
rm "$fixture/images/parcel-ssr:$sha-11"
if run 0 > "$fixture/out" 2>&1; then die 'Accepted a missing image'; fi
grep -F "localhost/parcel-ssr:$sha-11" "$fixture/out"
touch "$fixture/store-error"
status=0
run 0 > "$fixture/out" 2>&1 || status=$?
[[ $status == 125 ]] || die "Image-store status was $status, expected 125"
rm "$fixture/store-error"
touch "$fixture/inspect-error"
status=0
run 1 > "$fixture/out" 2>&1 || status=$?
[[ $status == 125 ]] || die "Image inspection status was $status, expected 125"
rm "$fixture/inspect-error"

# A pre-existing legacy bare tag is adopted only for an opted-in single image.
state=$fixture/legacy-state
names=(localhost/legacy)
printf '%064d\n' 5 > "$fixture/images/legacy:$sha"
count=$(cat "$fixture/build-count")
if run 0 > "$fixture/out" 2>&1; then die 'Adopted an untracked tag without legacy opt-in'; fi
run 0 yes > "$fixture/out"
selected "$sha" "$fixture/out"
[[ $(cat "$fixture/build-count") == "$count" ]]
printf '%064d\n' 6 > "$fixture/images/legacy:$sha"
if run 0 yes > "$fixture/out" 2>&1; then die 'Re-adopted a replaced legacy tag'; fi

echo 'Shared generation tests passed.'
