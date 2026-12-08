#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1
canonical=$fixture/canonical
consumer="$fixture/consumer checkout"
vendor=$consumer/scripts/production-contract
prefix=authoring-production-makefiles/contract
mkdir -p -- "$canonical/scripts" "$canonical/$prefix" "$vendor"

cp -- "$root/$prefix/files" "$canonical/$prefix/files"
mapfile -t files < "$canonical/$prefix/files"
for file in "${files[@]}"; do
    cp -- "$root/$prefix/$file" "$canonical/$prefix/$file"
done
retired=fixture-retired.sh
printf '%s\n' "$retired" >> "$canonical/$prefix/files"
printf '# Previously shared module\n' > "$canonical/$prefix/$retired"
files+=("$retired")
printf 'not shared\n' > "$canonical/$prefix/fixture-unlisted.sh"
printf 'local app helper\n' > "$consumer/scripts/app.sh"
printf 'local contract adapter\n' > "$vendor/app-adapter.sh"

sync_contract=$canonical/scripts/sync-contract.sh
cp -- "$root/scripts/sync-contract.sh" "$sync_contract"
git -C "$canonical" init -q
git -C "$canonical" add .
git -C "$canonical" -c user.name=Fixture -c user.email=fixture@example.test commit -qm 'Requested revision'
revision=$(git -C "$canonical" rev-parse HEAD)

changed=${files[0]}
printf '\n# Newer commit\n' >> "$canonical/$prefix/$changed"
sed -i '$d' "$canonical/$prefix/files"
git -C "$canonical" rm -q -- "$prefix/$retired"
git -C "$canonical" -c user.name=Fixture -c user.email=fixture@example.test commit -qam 'Newer revision'
new_revision=$(git -C "$canonical" rev-parse HEAD)
printf '\n# Working tree changes\n' >> "$canonical/$prefix/$changed"

bash "$sync_contract" "$revision" "$consumer"
[[ $(< "$vendor/PIN") == "$revision" ]]
for file in "${files[@]}"; do
    git -C "$canonical" show "$revision:$prefix/$file" | cmp -- - "$vendor/$file"
done
[[ ! -e $vendor/fixture-unlisted.sh ]]
[[ $(< "$consumer/scripts/app.sh") == 'local app helper' ]]
[[ $(< "$vendor/app-adapter.sh") == 'local contract adapter' ]]
diff -u -- <(printf '%s\n' PIN "${files[@]}") <(cut -c 67- "$vendor/SHA256SUMS")
(cd -- "$vendor" && sha256sum --check --strict SHA256SUMS)
first_identity=$(stat -c '%i:%Y' -- "$vendor/$changed")
bash "$sync_contract" "$revision" "$consumer"
[[ $(stat -c '%i:%Y' -- "$vendor/$changed") == "$first_identity" ]]
bash "$sync_contract" --check "$revision" "$consumer"

printf 'local drift\n' > "$vendor/$changed"
if bash "$sync_contract" --check "$revision" "$consumer"; then
    echo 'Checking a changed vendored file unexpectedly succeeded' >&2
    exit 1
fi
[[ $(< "$vendor/$changed") == 'local drift' ]]
rm -- "$vendor/$changed"
if bash "$sync_contract" --check "$revision" "$consumer"; then
    echo 'Checking a missing vendored file unexpectedly succeeded' >&2
    exit 1
fi
[[ ! -e $vendor/$changed ]]
bash "$sync_contract" "$revision" "$consumer"
bash "$sync_contract" --check "$revision" "$consumer"
[[ $(< "$consumer/scripts/app.sh") == 'local app helper' ]]
[[ $(< "$vendor/app-adapter.sh") == 'local contract adapter' ]]

expect_failure() {
    local expected=$1 output
    shift
    if output=$(bash "$sync_contract" "$@" 2>&1); then
        printf 'Expected sync to fail with: %s\n' "$expected" >&2
        exit 1
    fi
    if [[ "$output" != *"$expected"* ]]; then
        printf 'Expected sync to report %s, got:\n%s\n' "$expected" "$output" >&2
        exit 1
    fi
}

expect_failure "Retired contract file at $vendor/$retired" --check "$new_revision" "$consumer"
[[ -f "$vendor/$retired" ]]
[[ $(< "$vendor/app-adapter.sh") == 'local contract adapter' ]]

mv -- "$vendor/$retired" "$fixture/old-module"
ln -s -- "$fixture/missing-module" "$vendor/$retired"
expect_failure "Refusing to remove a non-regular file: $vendor/$retired" "$new_revision" "$consumer"
[[ -L "$vendor/$retired" ]]
rm -- "$vendor/$retired"
mkfifo -- "$vendor/$retired"
expect_failure "Refusing to remove a non-regular file: $vendor/$retired" "$new_revision" "$consumer"
[[ -p "$vendor/$retired" ]]
rm -- "$vendor/$retired"
mv -- "$fixture/old-module" "$vendor/$retired"
bash "$sync_contract" --check "$revision" "$consumer"
git -C "$consumer" init -q
git -C "$consumer" add .
git -C "$consumer" -c user.name=Fixture -c user.email=fixture@example.test commit -qm 'Vendor the original contract'
cp -- "$vendor/$retired" "$fixture/leftover-module"

bash "$sync_contract" "$new_revision" "$consumer"
if [[ -e "$vendor/$retired" ]]; then
    echo 'Sync left a retired contract module in the consumer' >&2
    exit 1
fi
[[ $(< "$vendor/app-adapter.sh") == 'local contract adapter' ]]
(cd -- "$vendor" && sha256sum --check --strict SHA256SUMS)
bash "$sync_contract" --check "$new_revision" "$consumer"

# An older sync could update PIN and SHA256SUMS without removing the retired module.
cp -- "$fixture/leftover-module" "$vendor/$retired"
git -C "$consumer" add .
git -C "$consumer" -c user.name=Fixture -c user.email=fixture@example.test commit -qm 'Update contract without deleting obsolete files'
expect_failure "Retired contract file at $vendor/$retired" --check "$new_revision" "$consumer"
cmp -- "$fixture/leftover-module" "$vendor/$retired"
rm -- "$vendor/$retired"
ln -s -- "$fixture/missing-module" "$vendor/$retired"
expect_failure "Refusing to remove a non-regular file: $vendor/$retired" "$new_revision" "$consumer"
[[ -L "$vendor/$retired" ]]
rm -- "$vendor/$retired"
cp -- "$fixture/leftover-module" "$vendor/$retired"
bash "$sync_contract" "$new_revision" "$consumer"
[[ ! -e $vendor/$retired && $(< "$vendor/app-adapter.sh") == 'local contract adapter' ]]
bash "$sync_contract" --check "$new_revision" "$consumer"

local_consumer="$fixture/local-only consumer"
local_vendor=$local_consumer/scripts/production-contract
mkdir -p -- "$local_vendor"
printf 'same name, local content\n' > "$local_vendor/$retired"
git -C "$local_consumer" init -q
bash "$sync_contract" "$new_revision" "$local_consumer"
git -C "$local_consumer" add .
git -C "$local_consumer" -c user.name=Fixture -c user.email=fixture@example.test commit -qm 'Vendor the newer contract'
bash "$sync_contract" --check "$new_revision" "$local_consumer"
bash "$sync_contract" "$new_revision" "$local_consumer"
[[ $(< "$local_vendor/$retired") == 'same name, local content' ]]

printf '%s\n' "$revision" > "$vendor/PIN"
expect_failure "Contract drift at $vendor/PIN" --check "$new_revision" "$consumer"
printf '%s\n' "$new_revision" > "$vendor/PIN"
printf '\n' >> "$vendor/SHA256SUMS"
expect_failure "Contract drift at $vendor/SHA256SUMS" --check "$new_revision" "$consumer"

echo 'Vendoring tests passed.'
