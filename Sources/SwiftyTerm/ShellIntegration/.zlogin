export ZDOTDIR="${SWIFTYTERM_USER_ZDOTDIR:-$HOME}"
[[ -r "$ZDOTDIR/.zlogin" ]] && source "$ZDOTDIR/.zlogin"
source "$SWIFTYTERM_HOOKS/integration.zsh"
unset SWIFTYTERM_USER_ZDOTDIR SWIFTYTERM_HOOKS
