export ZDOTDIR="${SWIFTYTERM_USER_ZDOTDIR:-$HOME}"
# macOS /etc/zshrc uses the temporary ZDOTDIR when it sets the default history path.
[[ ${HISTFILE-} == "$SWIFTYTERM_HOOKS/.zsh_history" ]] && HISTFILE="$ZDOTDIR/.zsh_history"
[[ -r "$ZDOTDIR/.zshrc" ]] && source "$ZDOTDIR/.zshrc"
export SWIFTYTERM_USER_ZDOTDIR="${ZDOTDIR:-$HOME}"
export ZDOTDIR="$SWIFTYTERM_HOOKS"
