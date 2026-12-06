# shellcheck shell=bash

# Store the width in a caller variable so stdout remains attached to the terminal.
contract_help_width() {
    local -n _contract_help_width_result=$1
    local _contract_help_size _contract_help_rows _contract_help_columns

    _contract_help_width_result=80
    if [[ -t 1 ]] && { _contract_help_size=$(stty size 2>/dev/null); } <&1; then
        IFS=' ' read -r _contract_help_rows _contract_help_columns <<< "$_contract_help_size"
        if [[ $_contract_help_columns =~ ^[1-9][0-9]*$ ]]; then
            _contract_help_width_result=$((_contract_help_columns < 60 ? 60 : _contract_help_columns))
        fi
    fi
}

# Print one entry under a caller-supplied group heading, using contract_help_width's result.
contract_help_entry() {
    local help_label=${2//[[:cntrl:]]/ } help_description=${3//[[:cntrl:]]/ }
    local help_label_width=41 help_indent help_prefix help_line= help_word
    local -a help_words
    local IFS=' '

    help_label=${help_label%"${help_label##*[! ]}"}
    read -r -a help_words <<< "$help_description"
    if ((${#help_words[@]} == 0)); then
        printf '  %s\n' "$help_label"
        return
    fi

    local help_indent_width=$((help_label_width + 2))
    local help_description_width=$(($1 - help_indent_width))
    printf -v help_indent '%*s' "$help_indent_width" ''
    if ((${#help_label} < help_label_width)); then
        printf -v help_prefix '  %s%*s' "$help_label" "$((help_label_width - ${#help_label}))" ''
    else
        printf '  %s\n' "$help_label"
        help_prefix=$help_indent
    fi

    for help_word in "${help_words[@]}"; do
        if [[ -n $help_line ]]; then
            if ((${#help_line} + 1 + ${#help_word} <= help_description_width)); then
                help_line+=" $help_word"
                continue
            fi
            printf '%s%s\n' "$help_prefix" "$help_line"
            help_prefix=$help_indent
        fi
        while ((${#help_word} > help_description_width)); do
            printf '%s%s\n' "$help_prefix" "${help_word:0:help_description_width}"
            help_prefix=$help_indent
            help_word=${help_word:help_description_width}
        done
        help_line=$help_word
    done
    printf '%s%s\n' "$help_prefix" "$help_line"
}
