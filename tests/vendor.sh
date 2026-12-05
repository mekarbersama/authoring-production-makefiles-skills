#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
canonical="$fixture/canonical"
consumer="$fixture/consumer checkout"
vendor="$consumer/scripts/production-contract"
mkdir -p "$canonical"/{scripts,authoring-production-makefiles/contract} "$consumer/scripts"
printf 'verify.sh\n' > "$canonical/authoring-production-makefiles/contract/files"
printf 'first revision\n' > "$canonical/authoring-production-makefiles/contract/verify.sh"
printf 'not shared\n' > "$canonical/authoring-production-makefiles/contract/internal.sh"
printf 'local app helper\n' > "$consumer/scripts/app.sh"
git -C "$canonical" init -q
git -C "$canonical" add .
git -C "$canonical" -c user.name=Fixture -c user.email=fixture@example.test commit -qm fixture
revision=$(git -C "$canonical" rev-parse HEAD)
printf 'working tree changes\n' > "$canonical/authoring-production-makefiles/contract/verify.sh"

if [[ ! -f "$root/scripts/sync-contract.sh" ]]; then
    echo 'Vendoring command is missing' >&2
    exit 1
fi
cp "$root/scripts/sync-contract.sh" "$canonical/scripts/"
sync_contract="$canonical/scripts/sync-contract.sh"

bash "$sync_contract" "$revision" "$consumer"
[[ $(cat "$vendor/PIN") == "$revision" ]]
[[ $(cat "$vendor/verify.sh") == 'first revision' ]]
[[ ! -e "$vendor/internal.sh" ]]
[[ $(cat "$consumer/scripts/app.sh") == 'local app helper' ]]
(cd "$vendor" && sha256sum --check SHA256SUMS)
first_identity=$(stat -c '%i:%Y' "$vendor/verify.sh")
bash "$sync_contract" "$revision" "$consumer"
[[ $(stat -c '%i:%Y' "$vendor/verify.sh") == "$first_identity" ]]
bash "$sync_contract" --check "$revision" "$consumer"

printf 'local drift\n' > "$vendor/verify.sh"
if bash "$sync_contract" --check "$revision" "$consumer"; then
    echo 'Checking a changed vendored file unexpectedly succeeded' >&2
    exit 1
fi
[[ $(cat "$vendor/verify.sh") == 'local drift' ]]
rm "$vendor/verify.sh"
if bash "$sync_contract" --check "$revision" "$consumer"; then
    echo 'Checking a missing vendored file unexpectedly succeeded' >&2
    exit 1
fi
[[ ! -e "$vendor/verify.sh" ]]
bash "$sync_contract" "$revision" "$consumer"
bash "$sync_contract" --check "$revision" "$consumer"
[[ $(cat "$consumer/scripts/app.sh") == 'local app helper' ]]

echo 'Vendoring tests passed.'
