#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
contract=$root/authoring-production-makefiles/contract
grep -Fxq 'help.sh' "$contract/files" || {
    printf '%s\n' 'help.sh is missing from the contract manifest' >&2
    exit 1
}
source "$contract/help.sh"

die() { printf '%s\n' "$*" >&2; exit 1; }
show_help() {
    local help_columns
    contract_help_width help_columns
    printf 'Release\n'
    contract_help_entry "$help_columns" 'install' 'Register a stopped release for the selected source revision'
    printf '\nDevelopment\n'
    contract_help_entry "$help_columns" 'test' 'Run fixtures'
}

# Run the same fixture with stdout attached to a terminal or a pipe.
if [[ ${1-} == --show ]]; then
    show_help
    exit
fi

fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT
expected_help() {
    local first=$1 continuation
    shift
    printf 'Release\n  %-41s%s\n' install "$first"
    for continuation; do printf '%43s%s\n' '' "$continuation"; done
    printf '\nDevelopment\n  %-41s%s\n' test 'Run fixtures'
}

expected_help 'Register a stopped release for the' 'selected source revision' > "$fixture/expected-80"
show_help | cat > "$fixture/piped"
diff -u "$fixture/expected-80" "$fixture/piped"

expected_help 'Register a' 'stopped release' 'for the selected' 'source revision' > "$fixture/expected-60"
expected_help 'Register a stopped release for the selected source revision' > "$fixture/expected-140"
printf -v command '%q ' bash "$root/tests/help.sh" --show
for columns in 0 20 60 80 140; do
    script -qefc "stty -onlcr cols $columns && $command </dev/null" /dev/null > "$fixture/terminal-$columns"
done
for columns in 20 60; do
    diff -u "$fixture/expected-60" "$fixture/terminal-$columns"
done
for columns in 0 80; do
    diff -u "$fixture/expected-80" "$fixture/terminal-$columns"
done
diff -u "$fixture/expected-140" "$fixture/terminal-140"
script -qefc "stty -onlcr cols 140 && $command | cat" /dev/null > "$fixture/terminal-piped"
diff -u "$fixture/expected-80" "$fixture/terminal-piped"

if LC_ALL=C grep -q '[[:cntrl:]]\|[[:blank:]]$' "$fixture/piped" "$fixture"/terminal-*; then
    die 'Help contains trailing whitespace or control characters'
fi

printf '%s\n' 'Help formatter tests passed.'
