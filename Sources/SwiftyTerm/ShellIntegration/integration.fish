if not status is-interactive; or test "$TERM_PROGRAM" != SwiftyTerm
    return
end

if functions -q fish_mode_prompt
    functions --copy fish_mode_prompt __swiftyterm_original_mode_prompt
else
    function __swiftyterm_original_mode_prompt
    end
end
set -g __swiftyterm_command_id 1

set -g __swiftyterm_native_markers 0
if status test-feature mark-prompt; or begin
    # Fish 4.0 emitted native markers before it added the feature toggle.
    test $status -eq 2; and string match --quiet '4.0.*' "$version"
end
    set -g __swiftyterm_native_markers 1
else
    function __swiftyterm_preexec --on-event fish_preexec
        printf '\e]133;C\a'
    end
end

function __swiftyterm_postexec --on-event fish_postexec
    set -l result $status
    if test "$__swiftyterm_native_markers" = 0
        printf '\e]133;D;%d\a' $result
    end
    printf '\e]8370;%d;%d\a' $__swiftyterm_command_id $result
    set -g __swiftyterm_command_id (math "$__swiftyterm_command_id % 16777215 + 1")
end

function fish_mode_prompt
    # The mode prompt is drawn first in both emacs and vi modes.
    set -l mode_text (__swiftyterm_original_mode_prompt | string collect --no-trim-newlines)
    if test "$__swiftyterm_native_markers" = 0
        printf '\e]133;A\a'
    end
    # The first cell carries the command ID in its inactive underline color.
    printf '\e[58:2::%d:%d:%dm \e[59m' \
        (math "floor($__swiftyterm_command_id / 65536)") \
        (math "floor($__swiftyterm_command_id / 256) % 256") \
        (math "$__swiftyterm_command_id % 256")
    printf '%s' "$mode_text"
end
