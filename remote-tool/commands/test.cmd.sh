# remote test — can the build host be reached?
#
# A build host that has just been launched takes a moment to answer:
# the instance needs a public IP, and the ssh daemon needs to be up.
# This is the check that says which of those is still outstanding, so
# a build does not fail on a host that was simply not ready yet.
#
# Usage:
#   bb remote test          ; check the host answers
#   bb remote test --wait   ; wait for it to answer

me "$BASH_SOURCE" #tradition

command="test"
s_description="check the build host answers ssh"
s_usage=\
"
$breadcrumbs            ; check the host answers
$breadcrumbs --wait     ; wait for the host to answer
"

$METADATAONLY && return

$GDEBUG && echo "Command: '$command'"

WAIT=false
for arg in "$@"; do
    case "$arg" in
        --wait) WAIT=true ;;
        --*)    ;;
        -*)     ;;
    esac
done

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

# How long to wait. A fresh instance is slow: the image boots, the
# network comes up, sshd starts. Two minutes is generous for that
# and short enough to fail visibly rather than hang.
timeout="${REMOTE_WAIT:-120}"
interval="${REMOTE_WAIT_INTERVAL:-5}"

check_host ()
{
    local out
    out="$(ssh "${ssh_options[@]}" -o ConnectTimeout=10 "$remote_host" echo "ok" 2>/dev/null)"
    [[ "$out" == "ok" ]]
}

if ! check_host; then
    if ! $WAIT; then
        echo "host: $remote_host  not answering"
        exit 1
    fi

    echo "host: $remote_host  waiting (up to ${timeout}s)"
    local waited=0
    while (( waited < timeout )); do
        sleep "$interval"
        waited=$(( waited + interval ))
        if check_host; then
            echo "host: $remote_host  ok (after ${waited}s)"
            exit 0
        fi
    done

    echo "host: $remote_host  did not answer after ${timeout}s" >&2
    exit 1
fi

echo "host: $remote_host  ok"
exit 0
