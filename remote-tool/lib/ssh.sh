#!/usr/bin/env bash
# remote-tool/lib/ssh.sh — how the build host is reached.
#
# A build host is disposable: it is rented, used, and destroyed. The
# provider reuses its address, so the next host comes back at the
# same IP with a different host key — and ssh refuses a changed key
# for a machine that was never the same machine twice.
#
# The estate already has a convention for this. Its
# ssh-tool/config/preparation.ssh_config carries:
#
#   Host prep^* reset^*
#       User root
#       UserKnownHostsFile /dev/null
#       StrictHostKeyChecking no
#       LogLevel QUIET
#
# and the nixbox unlock reaches a freshly created box as
# "prep^$host". The pattern is the right answer: there is nothing to
# protect in a host key for a box that is about to be deleted, and
# checking it only produces "REMOTE HOST IDENTIFICATION HAS CHANGED"
# for a host that was never the same machine twice.
#
# But bb cannot rely on that being installed. bb is a tool people
# install on their own machine, and the estate's ssh_config is not
# part of its installation. So bb passes the same options itself:
# they are the portable form of the pattern, and they work whatever
# the user's ~/.ssh/config happens to say.
#
# The options are set on the array named by the first argument, which
# is the caller's ssh_options.

# remote_ssh_options() — the ssh options for reaching a build host.
#
# Usage:
#   ssh_options=()
#   remote_ssh_options ssh_options "$REMOTE_KEY"
#
# The key is the box's own, from the Ssh orthogonal. It is checked
# first: a key that is not there is a mistake worth reporting, and
# ssh's own error for it ("Permission denied") does not say which key
# was missing.
remote_ssh_options ()
{
    local -n _opts="$1"
    local key="${2:-}"

    if [[ -n "$key" ]]; then
        if [[ ! -f "$key" ]]; then
            echo "error: the key for this host is not there: $key" >&2
            return 1
        fi
        _opts+=(-i "$key")

        # Only that key is offered.
        #
        # Without this, ssh offers every key the agent has before it
        # gets to the box's own, and the box refuses them all — it
        # knows one key and no other. The server's MaxAuthTries runs
        # out before ssh reaches the right key, and it says "Too many
        # authentication failures", which says nothing about which
        # key was the problem.
        #
        # Then ssh falls back to a password, and the askpass helper is
        # asked for one. In a script that is a hang: the helper waits
        # for an answer that is never coming, and the command sits
        # there until it times out.
        #
        # The box's key is the only key that can work, so it is the
        # only one offered.
        _opts+=(-o IdentitiesOnly=yes)
    fi

    # Never ask for a password.
    #
    # A build host has a key, and the key is either right or it is
    # not. A password prompt cannot help with either: there is no
    # password, and the prompt is a hang in a script. So the attempt
    # fails at once, with the reason, instead of waiting for an answer
    # that is never coming.
    _opts+=(-o BatchMode=yes)

    # The host key is not checked, for the reasons above.
    _opts+=(-o StrictHostKeyChecking=no)
    _opts+=(-o UserKnownHostsFile=/dev/null)

    # The timeouts.
    #
    # Without them ssh waits for ever: it does not give up on a host
    # that does not answer, and it does not notice that the machine
    # it was talking to has been replaced underneath it.
    #
    # That is not a theoretical problem. The conversion runs the
    # installer's download over ssh, and then kexecs the box into the
    # installer — which replaces the kernel under the very ssh
    # connection that is running it. The download had finished, but
    # the connection never closed, and the conversion sat there for
    # seventy-eight minutes.
    #
    # The connect timeout is for a host that does not answer at all.
    # The keepalive is for one that answers but has gone away: ssh
    # asks, and if nothing comes back it gives up.
    #
    # The keepalive is generous, because the long jobs are quiet for
    # a long time — an install fetches a closure and builds a system
    # without saying anything for minutes at a stretch, and the fetch
    # of a big closure is quiet for ten minutes and more.
    #
    # At ten seconds and three tries, ssh gave up in thirty and took
    # the install with it. At sixty and ten, it gave up in ten
    # minutes, and the install died mid-fetch with no error anywhere:
    # the log simply stopped.
    #
    # Five minutes and twenty tries is an hour of silence, which is
    # longer than any install takes between saying anything.
    _opts+=(-o ConnectTimeout=10)
    _opts+=(-o ServerAliveInterval=300)
    _opts+=(-o ServerAliveCountMax=20)

    return 0
}

# remote_known_hosts() — the file hydrabox keeps its host keys in.
#
# hydrabox has its own, and does not use the user's. A build host's
# key says nothing — the host is deleted and recreated, and the
# provider reuses the address — so recording it in the user's
# permanent known_hosts only leaves a stale entry behind that makes
# the next build fail.
#
# The user's file is left exactly as it was.
remote_known_hosts ()
{
    local dir="${HYDRABOX_KNOWN_HOSTS_DIR:-${g_dir:-.}/config}"

    mkdir -p "$dir" 2>/dev/null || true
    printf '%s' "$dir/known_hosts"
}

# remote_run_within() — run a command, and give up after a time.
#
# Usage:
#   remote_run_within 300 mutagen sync flush "$session"
#
# macOS has no timeout command of its own, and hydrabox is a tool
# people install, so it cannot assume the GNU coreutils are there.
# The wait is done here instead: the command runs in the background,
# and is killed if it is still going when the time is up.
#
# The command's output is passed through, so the caller sees it.
remote_run_within ()
{
    local seconds="$1"
    shift

    "$@" &
    local pid=$!

    # Wait for it, up to the time. "kill -0" says whether the process
    # is still there, which is how it is known to have finished.
    local waited=0
    while kill -0 "$pid" 2>/dev/null; do
        if [[ "$waited" -ge "$seconds" ]]; then
            kill "$pid" 2>/dev/null || true
            wait "$pid" 2>/dev/null || true
            return 124
        fi
        sleep 1
        waited=$(( waited + 1 ))
    done

    wait "$pid"
}
