if not status is-interactive; or test "$TERM_PROGRAM" != SwiftyTerm
    return
end

# Keep the user's prompt and give it the original command's status.
functions --copy fish_prompt __swiftyterm_original_prompt
set -g __swiftyterm_command_id 1

function __swiftyterm_preexec --on-event fish_preexec
    printf '\e]133;C\a'
end

function __swiftyterm_postexec --on-event fish_postexec
    set -l result $status
    printf '\e]133;D;%d\a\e]8370;%d;%d\a' $result $__swiftyterm_command_id $result
    set -g __swiftyterm_command_id (math "$__swiftyterm_command_id % 16777215 + 1")
end

function __swiftyterm_restore_status
    return $argv[1]
end

function fish_prompt
    set -l result $status
    # The first cell carries the command ID in its inactive underline color.
    printf '\e]133;A\a\e[58:2::%d:%d:%dm \e[59m' \
        (math "floor($__swiftyterm_command_id / 65536)") \
        (math "floor($__swiftyterm_command_id / 256) % 256") \
        (math "$__swiftyterm_command_id % 256")
    __swiftyterm_restore_status $result
    __swiftyterm_original_prompt
end
