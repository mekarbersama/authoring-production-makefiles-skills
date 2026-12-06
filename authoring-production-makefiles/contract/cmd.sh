# shellcheck shell=bash

# Parse CMD into a caller-owned indexed array. Only publish arguments on success.
contract_parse_cmd() {
    local LC_ALL=C _contract_cmd_input=$1 _contract_cmd_index _contract_cmd_character _contract_cmd_next
    local _contract_cmd_quote= _contract_cmd_word= _contract_cmd_quoted=false
    local -a _contract_cmd_words=()
    local -n _contract_cmd_result=$2

    for ((_contract_cmd_index = 0; _contract_cmd_index < ${#_contract_cmd_input}; _contract_cmd_index++)); do
        _contract_cmd_character=${_contract_cmd_input:_contract_cmd_index:1}
        if [[ -n $_contract_cmd_quote ]]; then
            if [[ $_contract_cmd_character == "$_contract_cmd_quote" ]]; then
                _contract_cmd_quote=
            elif [[ $_contract_cmd_quote == '"' && $_contract_cmd_character == '\' ]]; then
                _contract_cmd_next=${_contract_cmd_input:_contract_cmd_index+1:1}
                case $_contract_cmd_next in
                    '"'|'\')
                        _contract_cmd_word+=$_contract_cmd_next
                        _contract_cmd_index=$((_contract_cmd_index + 1))
                        ;;
                    *) _contract_cmd_word+=$_contract_cmd_character ;;
                esac
            else
                _contract_cmd_word+=$_contract_cmd_character
            fi
            continue
        fi

        case $_contract_cmd_character in
            '\')
                _contract_cmd_index=$((_contract_cmd_index + 1))
                if ((_contract_cmd_index == ${#_contract_cmd_input})); then
                    printf '%s\n' 'Cannot parse CMD with a trailing backslash.' >&2
                    return 1
                fi
                _contract_cmd_word+=${_contract_cmd_input:_contract_cmd_index:1}
                ;;
            "'"|'"')
                _contract_cmd_quote=$_contract_cmd_character
                _contract_cmd_quoted=true
                ;;
            [[:space:]])
                if [[ -n $_contract_cmd_word || $_contract_cmd_quoted == true ]]; then
                    _contract_cmd_words+=("$_contract_cmd_word")
                    _contract_cmd_word=
                    _contract_cmd_quoted=false
                fi
                ;;
            *) _contract_cmd_word+=$_contract_cmd_character ;;
        esac
    done

    case $_contract_cmd_quote in
        "'") printf '%s\n' 'Cannot parse CMD with an unclosed single quote.' >&2; return 1 ;;
        '"') printf '%s\n' 'Cannot parse CMD with an unclosed double quote.' >&2; return 1 ;;
    esac
    if [[ -n $_contract_cmd_word || $_contract_cmd_quoted == true ]]; then _contract_cmd_words+=("$_contract_cmd_word"); fi
    _contract_cmd_result=("${_contract_cmd_words[@]}")
}
