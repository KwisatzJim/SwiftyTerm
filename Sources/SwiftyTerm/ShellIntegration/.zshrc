_swiftyterm_restore_zdotdir
# macOS /etc/zshrc uses the temporary ZDOTDIR when it sets the default history path.
[[ ${HISTFILE-} == "$SWIFTYTERM_HOOKS/.zsh_history" ]] && HISTFILE="${ZDOTDIR:-$HOME}/.zsh_history"
[[ -r "${ZDOTDIR-$HOME}/.zshrc" ]] && source "${ZDOTDIR-$HOME}/.zshrc"
_swiftyterm_next_startup_file
