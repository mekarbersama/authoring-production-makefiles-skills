#!/usr/bin/env bash
set -euo pipefail

root=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)
contract=$root/authoring-production-makefiles/contract
grep -Fxq 'cmd.sh' "$contract/files" || {
    printf '%s\n' 'cmd.sh is missing from the contract manifest' >&2
    exit 1
}
source "$contract/cmd.sh"
fixture=$(mktemp -d)
trap 'rm -rf -- "$fixture"' EXIT

die() { printf '%s\n' "$*" >&2; exit 1; }
assert_args() {
    local input=$1 index
    local -a arguments=(stale)
    shift
    contract_parse_cmd "$input" arguments
    [[ ${#arguments[@]} == "$#" ]] || die "Unexpected argument count for $input"
    for ((index = 0; index < $#; index++)); do
        [[ ${arguments[index]} == "${@:index+1:1}" ]] || die "Unexpected argument $((index + 1)) for $input"
    done
}

cmd_words=(stale)
contract_parse_cmd 'new arguments' cmd_words
[[ ${#cmd_words[@]} == 2 && ${cmd_words[0]} == new && ${cmd_words[1]} == arguments ]] ||
    die 'CMD parser did not update the caller array'

assert_args ''
assert_args $' \t\n\v\f\r'
assert_args $'route:list\t--json\n--compact' route:list --json --compact
assert_args "operator:custom --name='Jane Doe' \"two words\" before' middle 'after \"\" ''" \
    operator:custom '--name=Jane Doe' 'two words' 'before middle after' '' ''

IFS= read -r escaped <<'CMD'
operator:custom "escaped \"quote\" and \\slash" outside\ space \" '\literal\' "keep\q"
CMD
assert_args "$escaped" operator:custom 'escaped "quote" and \slash' 'outside space' '"' '\literal\' 'keep\q'

(
    cd "$fixture"
    touch glob-match
    IFS= read -r literals <<'CMD'
operator:custom $HOME ${HOME} $$ "$(touch shell-expanded)" "`touch backtick-expanded`" "$(info Make expansion)" $(MAKE) * ? [a-z] ; | & < >
CMD
    assert_args "$literals" operator:custom '$HOME' '${HOME}' '$$' '$(touch shell-expanded)' \
        '`touch backtick-expanded`' '$(info Make expansion)' '$(MAKE)' '*' '?' '[a-z]' ';' '|' '&' '<' '>'
    [[ ! -e shell-expanded && ! -e backtick-expanded ]] || die 'CMD parsing executed input'
)

assert_rejected() {
    local -a arguments=(previous)
    if contract_parse_cmd "$1" arguments 2> "$fixture/error"; then
        die "Accepted invalid CMD: $1"
    fi
    [[ $(< "$fixture/error") == "$2" ]] || die "Unexpected syntax error for $1"
    [[ ${arguments[*]} == previous ]] || die 'Invalid CMD modified arguments'
}

assert_rejected "route:list '" 'Cannot parse CMD with an unclosed single quote.'
assert_rejected 'route:list "' 'Cannot parse CMD with an unclosed double quote.'
assert_rejected 'route:list \' 'Cannot parse CMD with a trailing backslash.'

printf '%s\n' 'CMD parser tests passed.'
