# remote exec — run a command on the build host.
#
# This is how the build runs: 'bb remote exec -- bash build.sh'.
#
# The exit status is the point. The vendored original ended with
# "|| true", which is right for an ad-hoc command and wrong for a
# build — a build that failed must say so, because whether the build
# succeeded is the thing the whole lifecycle is reporting.
#
# Usage:
#   bb remote exec -- <command> [args...]
#
# The configuration comes from REMOTE_TARGET, which the box model
# generates: 'root@<host>:<path>'.

me "$BASH_SOURCE" #tradition

command="exec"
s_description="run a command on the build host"
s_usage=\
"
$breadcrumbs -- <command> [args...]   ; run a command on the build host
"

$METADATAONLY && return

$GDEBUG && echo "Command: '$command'"

args=()
while [[ $# -gt 0 ]]; do
    case "$1" in
        --) shift; args=("$@"); break ;;
        --*) ;;
        -*)  ;;
        *)   args+=("$1") ;;
    esac
    shift
done

if [[ ${#args[@]} -eq 0 ]]; then
    echo "error: nothing to run" >&2
    echo "  usage: $breadcrumbs -- <command> [args...]" >&2
    exit 1
fi

remote_target="${REMOTE_TARGET:-}"
if [[ -z "$remote_target" ]]; then
    echo "error: no REMOTE_TARGET configured" >&2
    echo "  a build host is resolved first: bb host-select [name]" >&2
    exit 1
fi

remote_host="${remote_target%:*}"

ssh_options=()
$VERBOSE && ssh_options+=('-v')
$DDEBUG && ssh_options+=('-vv')

# The key and the host key policy, both from the shared helper.
# shellcheck source=../lib/ssh.sh
source "${HYDRABOX_LIB:-${my_dir}/../lib}/ssh.sh" || exit 1
remote_ssh_options ssh_options "${REMOTE_KEY:-}" || exit 1

# The command, for the message. The framework's IFS is newline-and-tab,
# so "${args[*]}" would join the words with newlines — the display is
# joined with a space explicitly.
#
# And the command itself is run as one argument.
#
# The framework splits a command on newlines, so a command given as
# several lines arrives as one argument per line, and each line is
# run as a command of its own. That is right for a list of things to
# do, and wrong for a command that is one thing written over several
# lines — the second line is run on its own, and a line that starts
# with an option is read as an option of the command rather than as
# part of it.
#
# So the command is joined into one argument here, with the lines
# separated by semicolons, and that is what is run.
if [[ ${#args[@]} -gt 1 ]]; then
    command_text=""
    for arg in "${args[@]}"; do
        command_text+="${arg}; "
    done
    args=("${command_text%; }")
fi

display_args="${args[*]}"
display_args="${display_args//$'\n'/ }"

$LOUD && echo "ssh ${ssh_options[*]} ${remote_host} ${display_args}"

# The command runs, and it may read stdin.
#
# ssh is given no -n here, on purpose. The framework's DRYRUN is true
# by default — a dry run is the default for everything else in the
# estate — but this command always runs: running a command on a build
# host is not a destructive act, and making it ask for --confirm would
# put a confirmation between the operator and the build they asked
# for.
#
# -n would redirect ssh's stdin from /dev/null, and that would throw
# away the piped script that `bb build` sends the prep in. A build
# that reads stdin gets the terminal, which is what it expects.
#
# The status is the result. It is not swallowed: a failed build must
# fail, or the lifecycle reports a success that did not happen.
ssh "${ssh_options[@]}" "$remote_host" "${args[@]}"
exit $?
