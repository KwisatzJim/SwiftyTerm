# Restore the user's real value before sourcing their startup files. Zsh
# uses HOME to find files when ZDOTDIR is unset, but leaves the variable unset.
typeset +x SWIFTYTERM_HOOKS
if (( ${+SWIFTYTERM_USER_ZDOTDIR} )); then
    typeset +x SWIFTYTERM_USER_ZDOTDIR
    _swiftyterm_zdotdir_exported=yes
fi

_swiftyterm_restore_zdotdir() {
    if (( ! ${+SWIFTYTERM_USER_ZDOTDIR} )); then
        unset ZDOTDIR
    elif [[ ${_swiftyterm_zdotdir_exported-} == yes ]]; then
        typeset -gx ZDOTDIR="$SWIFTYTERM_USER_ZDOTDIR"
    else
        typeset -g +x ZDOTDIR="$SWIFTYTERM_USER_ZDOTDIR"
    fi
}

_swiftyterm_finish_startup() {
    unset SWIFTYTERM_USER_ZDOTDIR SWIFTYTERM_HOOKS _swiftyterm_zdotdir_exported
    unfunction _swiftyterm_restore_zdotdir _swiftyterm_next_startup_file _swiftyterm_finish_startup
}

_swiftyterm_next_startup_file() {
    if [[ ! -o rcs || ${(t)ZDOTDIR-} == *readonly* ]]; then
        _swiftyterm_finish_startup
        return
    fi
    if (( ${+ZDOTDIR} )); then
        SWIFTYTERM_USER_ZDOTDIR="$ZDOTDIR"
        if [[ ${(t)ZDOTDIR} == *export* ]]; then
            _swiftyterm_zdotdir_exported=yes
        else
            unset _swiftyterm_zdotdir_exported
        fi
    else
        unset SWIFTYTERM_USER_ZDOTDIR _swiftyterm_zdotdir_exported
    fi
    typeset -g +x ZDOTDIR="$SWIFTYTERM_HOOKS"
}

_swiftyterm_restore_zdotdir
[[ -r "${ZDOTDIR-$HOME}/.zshenv" ]] && source "${ZDOTDIR-$HOME}/.zshenv"
_swiftyterm_next_startup_file
