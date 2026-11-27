[[ -o interactive && $TERM_PROGRAM == SwiftyTerm ]] || return 0
typeset -gi _swiftyterm_running=0 _swiftyterm_command_id=1
typeset -g _swiftyterm_marker=''

_swiftyterm_precmd() {
    local result=$?
    local old="$_swiftyterm_marker" color
    if (( _swiftyterm_running )); then
        printf '\e]133;D;%d\a\e]8370;%d;%d\a' "$result" "$_swiftyterm_command_id" "$result"
        _swiftyterm_running=0
        (( _swiftyterm_command_id = _swiftyterm_command_id % 16777215 + 1 ))
    fi
    [[ -n $old && $PROMPT == "$old"* ]] && PROMPT=${PROMPT#"$old"}
    # The first cell carries the command ID in its inactive underline color.
    printf -v color '\e[58:2::%d:%d:%dm' $((_swiftyterm_command_id >> 16)) $(((_swiftyterm_command_id >> 8) & 255)) $((_swiftyterm_command_id & 255))
    _swiftyterm_marker='%{'$'\e]133;A\a'"$color"'%} %{'$'\e[59m''%}'
    PROMPT="$_swiftyterm_marker$PROMPT"
}

_swiftyterm_preexec() {
    _swiftyterm_running=1
    printf '\e]133;C\a'
}

autoload -Uz add-zsh-hook
add-zsh-hook precmd _swiftyterm_precmd
add-zsh-hook preexec _swiftyterm_preexec
