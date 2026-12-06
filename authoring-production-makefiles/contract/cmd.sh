# shellcheck shell=bash

# Parse CMD into a caller-owned indexed array. Only publish arguments on success.
contract_parse_cmd() {
    local LC_ALL=C cmd_input=$1 cmd_index cmd_character cmd_next cmd_quote= cmd_word= cmd_quoted=false
    local -a cmd_words=()
    local -n cmd_result=$2

    for ((cmd_index = 0; cmd_index < ${#cmd_input}; cmd_index++)); do
        cmd_character=${cmd_input:cmd_index:1}
        if [[ -n $cmd_quote ]]; then
            if [[ $cmd_character == "$cmd_quote" ]]; then
                cmd_quote=
            elif [[ $cmd_quote == '"' && $cmd_character == '\' ]]; then
                cmd_next=${cmd_input:cmd_index+1:1}
                case $cmd_next in
                    '"'|'\')
                        cmd_word+=$cmd_next
                        cmd_index=$((cmd_index + 1))
                        ;;
                    *) cmd_word+=$cmd_character ;;
                esac
            else
                cmd_word+=$cmd_character
            fi
            continue
        fi

        case $cmd_character in
            '\')
                cmd_index=$((cmd_index + 1))
                if ((cmd_index == ${#cmd_input})); then
                    printf '%s\n' 'Cannot parse CMD with a trailing backslash.' >&2
                    return 1
                fi
                cmd_word+=${cmd_input:cmd_index:1}
                ;;
            "'"|'"')
                cmd_quote=$cmd_character
                cmd_quoted=true
                ;;
            [[:space:]])
                if [[ -n $cmd_word || $cmd_quoted == true ]]; then
                    cmd_words+=("$cmd_word")
                    cmd_word=
                    cmd_quoted=false
                fi
                ;;
            *) cmd_word+=$cmd_character ;;
        esac
    done

    case $cmd_quote in
        "'") printf '%s\n' 'Cannot parse CMD with an unclosed single quote.' >&2; return 1 ;;
        '"') printf '%s\n' 'Cannot parse CMD with an unclosed double quote.' >&2; return 1 ;;
    esac
    if [[ -n $cmd_word || $cmd_quoted == true ]]; then cmd_words+=("$cmd_word"); fi
    cmd_result=("${cmd_words[@]}")
}
