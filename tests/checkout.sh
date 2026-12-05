#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
die() { printf '%s\n' "$*" >&2; exit 1; }
if [[ ! -f $root/authoring-production-makefiles/contract/checkout.sh ]]; then
    die 'Shared checkout primitives are missing'
fi
source "$root/authoring-production-makefiles/contract/checkout.sh"

repo="$fixture/source"
git init -q -b release "$repo"
git -C "$repo" remote add origin "$fixture/upstream"
git -C "$repo" config --local parcelMake.managed true
printf 'tracked\n' > "$repo/tracked"
git -C "$repo" add -- tracked
git -C "$repo" -c user.name=Fixture -c user.email=fixture@example.test commit -qm release
sha=$(git -C "$repo" rev-parse HEAD)
contract_checkout_identity "$repo" "$fixture/upstream" parcelMake.managed
if contract_checkout_identity "$repo" "$fixture/foreign" parcelMake.managed; then die 'Accepted wrong origin'; fi
ln -s "$repo" "$fixture/symlink"
if contract_checkout_identity "$fixture/symlink" "$fixture/upstream" parcelMake.managed; then die 'Accepted symlink'; fi
if contract_remote_contains "$repo" "$sha"; then die 'Accepted unpublished pin'; fi
git -C "$repo" update-ref refs/remotes/origin/release "$sha"
contract_remote_contains "$repo" "$sha"

contract_clean_source "$repo" Parcel
git -C "$repo" update-index --assume-unchanged tracked
if (contract_clean_source "$repo" Parcel) > "$fixture/error" 2>&1; then die 'Accepted hidden changes'; fi
grep -F 'Clear its Git index flags' "$fixture/error"
git -C "$repo" update-index --no-assume-unchanged tracked
touch "$repo/untracked"
if (contract_clean_source "$repo" Parcel) > "$fixture/error" 2>&1; then die 'Accepted untracked file'; fi
grep -F 'local changes' "$fixture/error"
rm -- "$repo/untracked"
ln -s "$fixture/absent" "$repo/.git/MERGE_HEAD"
if (contract_clean_source "$repo" Parcel) > "$fixture/error" 2>&1; then die 'Accepted dangling operation marker'; fi
grep -F 'Git operation in progress (MERGE_HEAD)' "$fixture/error"

mkdir "$fixture/staged" "$fixture/destination"
if contract_publish_checkout "$fixture/staged" "$fixture/destination"; then die 'Replaced an existing destination'; fi
[[ -d $fixture/staged ]]
rmdir "$fixture/destination"
contract_publish_checkout "$fixture/staged" "$fixture/destination"
[[ -d $fixture/destination && ! -e $fixture/staged ]]
echo 'Shared checkout tests passed.'
