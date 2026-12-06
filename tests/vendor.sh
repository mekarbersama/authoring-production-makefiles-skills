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
git -C "$canonical" -c user.name=Fixture -c user.email=fixture@example.test commit -qam 'Newer revision'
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

echo 'Vendoring tests passed.'
