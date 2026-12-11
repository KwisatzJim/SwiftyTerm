_swiftyterm_restore_zdotdir
[[ -r "${ZDOTDIR-$HOME}/.zlogin" ]] && source "${ZDOTDIR-$HOME}/.zlogin"
if [[ -o rcs ]]; then
    source "$SWIFTYTERM_HOOKS/integration.zsh"
fi
_swiftyterm_finish_startup
