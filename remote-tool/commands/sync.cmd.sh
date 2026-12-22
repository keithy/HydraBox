# remote sync — the two-way mutagen session with the build host.
#
# One session carries the build in both directions: the project's
# source goes out to the host, and the artefact comes home because
# the build writes into the synced tree.
#
# The session is the artefact's only way back, so it is started
# before the build and terminated with the host. A two-way session
# that outlives its box fails on every scan.
#
# The target is one host and one path. There are no tags and no host
# list, because a build has exactly one host: the box it was rented
# from. (The vendored original carried a tag/host indirection for
# serving many hosts from one tool; a build host is disposable and
# single, so that machinery was dropped.)
#
# Usage:
#   bb remote sync --confirm          ; start the session
#   bb remote sync --terminate        ; stop the session
#   bb remote sync --list             ; list active mutagen sessions
#   bb remote sync --show             ; show what would be started
#
# The configuration comes from REMOTE_TARGET, which the box model
# generates: 'root@<host>:<path>'.

me "$BASH_SOURCE" #tradition

command="sync"
s_description="two-way mutagen sync with the build host"
s_usage=\
"
$breadcrumbs --confirm          ; start the sync session
$breadcrumbs --terminate        ; stop the sync session
$breadcrumbs --list             ; list active mutagen sessions
$breadcrumbs --show             ; show the session that would be started
"

$METADATAONLY && return

$GDEBUG && echo "Command: '$command'"

TERMINATE=false
LIST_SESSIONS=false
SHOW_ONLY=false

for arg in "$@"; do
    case "$arg" in
        --terminate|--stop)  TERMINATE=true ;;
        --list)              LIST_SESSIONS=true ;;
        --show)              SHOW_ONLY=true ;;
        --*)                 ;;
        -*)                  ;;
    esac
done

if ! command -v mutagen &>/dev/null; then
    echo "error: mutagen not found on PATH" >&2
    exit 1
fi

# The target: 'root@<host>:<path>'. Split once, at the last colon,
# because the path may itself contain colons and the host never does.
remote_target="${REMOTE_TARGET:-}"
if [[ -z "$remote_target" ]]; then
    echo "error: no REMOTE_TARGET configured" >&2
    echo "  a build host is resolved first: bb host-select [name]" >&2
    exit 1
fi

remote_host="${remote_target%:*}"
remote_path="${remote_target#*:}"

# The session name carries the project and the host, so two projects
# sharing a host do not collide.
session_name="${REMOTE_SESSION:-hydrabox-${remote_host}}"

# The shared library: how the host is reached, and how a command is
# given a time.
# shellcheck source=../lib/ssh.sh
source "${HYDRABOX_LIB:-${my_dir}/../lib}/ssh.sh" || exit 1

# The host key of a disposable build host proves nothing: the box is
# deleted and recreated, the provider reuses the address, and the next
# host comes back at the same IP with a different key. Refusing it
# stops every build after the first.
#
# A *changed* key is fatal under every checking mode — ssh compares
# it with what it has and refuses before asking — so the stale entry
# is removed first. That is the estate's own reset^ pattern
# ("LocalCommand ssh-keygen -R %h"), applied automatically.
#
# The askpass answers the question when the key is simply unknown.
#
# The host key of a disposable build host proves nothing: the box is
# deleted and recreated, the provider reuses the address, and the next
# host comes back at the same IP with a different key.
#
# That has two halves, and ssh treats them differently:
#
#   an UNKNOWN key is asked about — the prompt runs through
#   SSH_ASKPASS, so the helper answers "yes" and the build goes on.
#
#   a CHANGED key is refused outright, before any question is asked.
#   ssh compares it with the one it has and gives up, and there is
#   nothing the askpass can do about that.
#
# So the entry for the address has to go first. That is the estate's
# own reset^ pattern ("LocalCommand ssh-keygen -R %h"), applied
# automatically, because a build host cannot be reached otherwise.
#
# It is set for every mutagen call, not just the create: terminating
# a session reaches the host too.
ssh_askpass="${HYDRABOX_ASKPASS:-${my_dir}/../bin/askpass}"
known_hosts_helper="${HYDRABOX_KNOWN_HOSTS:-${my_dir}/../bin/known-hosts}"
export SSH_ASKPASS="$ssh_askpass"
export SSH_ASKPASS_REQUIRE=force

# The address is the ssh target's host part: "root@1.2.3.4" is
# "1.2.3.4".
ssh_host="${remote_host##*@}"

if $LIST_SESSIONS; then
    mutagen sync list
    exit 0
fi

if $TERMINATE; then
    $LOUD && echo "terminating mutagen session: $session_name"
    # Forget the address's old host key first, for the same reason
    # the create does: a changed key is refused outright.
    "$known_hosts_helper" "$ssh_host" || true

    # The last cycle is forced first.
    #
    # The session is terminated while the build host is still alive,
    # and the artefact may still be on its way home: a fifty
    # megabyte binary takes a moment to cross. Terminating without
    # waiting throws it away — the build happened, the log came
    # home, and the thing that was built did not.
    #
    # So the session is told to finish its cycle, and to wait for it.
    # This is a flush and not a pause: a flush forces a cycle now and
    # transfers what is pending, while a pause only stops the session
    # watching — which would lose exactly what is being saved.
    #
    # It is given a time, because a host left running is a bill that
    # keeps arriving. If the transfer has not finished by then, the
    # session is terminated anyway and the host is released.
    flush_timeout="${REMOTE_FLUSH_TIMEOUT:-300}"
    $LOUD && echo "flushing the session — bringing the last of it home (up to ${flush_timeout}s)"
    # The flush is given a time, without needing the timeout command:
    # macOS has no timeout of its own, and a tool that people install
    # cannot assume the GNU coreutils are there.
    if ! remote_run_within "$flush_timeout" mutagen sync flush "$session_name"; then
        $LOUD && echo "warning: the session did not finish within ${flush_timeout}s — the last of it may not have come home" >&2
    fi

    $CONFIRM && mutagen sync terminate "$session_name" || true
    $DRYRUN && echo "${dim}dryrun:  --confirm required to proceed ${reset}"
    exit 0
fi

# The local end of the session: the project's directory. This is the
# payload — it is not the tool's own directory, and it is not a
# subdirectory of it.
local_dir="${REMOTE_LOCAL_DIR:-${REMOTE_PROJECT_DIR:-}}"
if [[ -z "$local_dir" ]]; then
    echo "error: no REMOTE_LOCAL_DIR configured" >&2
    echo "  the session syncs the project's directory, not the tool's" >&2
    exit 1
fi

$LOUD && echo "mutagen ${local_dir} <-> ${remote_host}:${remote_path}"

# What is not synced.
#
# The list is the build directories and the version control metadata:
# none of it belongs on the build host, and some of it is enormous.
# A Rust project's target/ is 700MB of compiled artefacts; syncing it
# would cost more time than the build.
#
# It is configurable, because a project's own idea of what to leave
# behind is worth having: REMOTE_IGNORE overrides the default.
#
# The ignore syntax is docker's, so a pattern is a path pattern and a
# "!" at the front takes a path back out of the ignore list.
#
# The build directory is skipped, and the artefact is taken back out
# of it. A Rust project's target/ is over a gigabyte of compiled
# artefacts, and syncing it would cost more time than the build. But
# the thing that was built is in there too — target/release/<name> —
# and that is the whole point of the exercise.
#
# So: target/* is ignored, and !target/release is not. The debug
# build stays behind, and the release build comes home.
#
# It is configurable, because a project's own idea of what to leave
# behind is worth having: REMOTE_IGNORE overrides the default.
remote_ignore="${REMOTE_IGNORE:-.git/*,node_modules/*,target/*,!target/release,*.tmp}"

if $SHOW_ONLY; then
    echo "session: $session_name"
    echo "would:   mutagen sync create --name $session_name \\"
    echo "           --mode two-way-resolved --watch-mode portable \\"
    echo "           --ignore-syntax docker \\"
    IFS=',' read -r -a ignore_list <<< "$remote_ignore"
    for entry in "${ignore_list[@]}"; do
        echo "           --ignore '$entry' \\"
    done
    echo "           '${local_dir}/' '${remote_host}:${remote_path}/'"
    exit 0
fi

ignore_args=()
IFS=',' read -r -a ignore_list <<< "$remote_ignore"
for entry in "${ignore_list[@]}"; do
    [[ -n "$entry" ]] && ignore_args+=(--ignore "$entry")
done

# Forget the address's old host key before connecting to it.
#
# The address was a build host before this one, with a different key,
# and ssh refuses a changed key outright. Removing the entry is the
# estate's own reset^ pattern, and it is safe here because a build
# host is thrown away.
"$known_hosts_helper" "$ssh_host" || true

$CONFIRM && mutagen sync create \
    --name "$session_name" \
    --mode two-way-resolved \
    --watch-mode portable \
    --ignore-syntax docker \
    "${ignore_args[@]}" \
    "${local_dir}/" "${remote_host}:${remote_path}/" || true

$DRYRUN && echo "${dim}dryrun:  --confirm required to proceed ${reset}"

exit 0
