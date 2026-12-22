#!/usr/bin/env bash
# `hb build` — the whole lifecycle.
#
#   1. rent      create the build host
#   2. wait      for it to answer ssh
#   3. sync      the two-way mutagen session — source out, artefact home
#   4. prep      install the toolchain the project needs
#   5. build     run the project's build task
#   6. release   destroy the host — ALWAYS, even when the build failed
#   7. report    what was built, where it is, what it cost
#
# The sync starts before the build, not after: the session carries the
# source out and the artefacts home, and it is the same session
# throughout.
#
# The release is not optional and it is not best-effort. A build host
# that is not destroyed is a bill that keeps arriving, so the release
# runs even when the build failed — and both facts are reported. A
# build that failed and left a server running is the worst outcome,
# because it costs money and looks finished.
#
# With --keep the host is left running, and with --park it is
# snapshotted and stopped. Both say what the host is still costing.
#
# Usage:
#   hb build                  ; the whole lifecycle
#   hb build --keep           ; leave the host running afterwards
#   hb build --park           ; snapshot and stop it afterwards
#   hb build --follow         ; tail the build log
#   hb build --host=<name>    ; use this host

me "$BASH_SOURCE" #tradition

s_description="build a project on a disposable build host"
s_usage=\
"
$breadcrumbs              ; the whole lifecycle
$breadcrumbs --keep       ; leave the host running afterwards
$breadcrumbs --park       ; snapshot and stop it afterwards
$breadcrumbs --host=<n>   ; use this host
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"
# shellcheck source=../remote-tool/lib/mechanism.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/mechanism.sh"
# The type of the project, and what it says is not synced. It is
# worked out from the project, which is here, not from the host.
# shellcheck source=../prep-tool/lib/project.sh
source "${g_dir}/prep-tool/lib/project.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/boxes}"
boxes_dir="${boxes_dir/#\~/$HOME}"

# The project to build. It is the current directory unless the
# project says otherwise — a project that runs the build from its own
# root needs no configuration at all.
project="${HB_PROJECT:-$PWD}"
project="${project/#\~/$HOME}"

# The host to build on. HB_HOST, or the default.
default_host="${HB_HOST:-hydra.lab}"

KEEP=false
PARK=false
FOLLOW=false
host="${default_host}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep)   KEEP=true ;;
        --park)   PARK=true ;;
        --follow) FOLLOW=true ;;
        --host=*) host="${1#--host=}" ;;
        --confirm|--dry-run|--help|-H) ;;
        -*) echo "error: unknown option: $1" >&2; exit 2 ;;
        *)  echo "error: unexpected argument: $1" >&2; exit 2 ;;
    esac
    shift
done

box_dir="${boxes_dir}/${host}"
# The box dir is absolute. A relative path that ends in a dotfile
# trips the mise shim for jq — "jq: open boxes/x/.box.json: no such
# file or directory", for a file that is there. The shim is not
# HydraBox's to fix, so the path is made absolute rather than worked
# around.
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"
if [[ ! -f "${box_dir}/.box.json" ]]; then
    echo "error: no build host named '$host'" >&2
    echo "  looked in $boxes_dir" >&2
    echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
    exit 1
fi

shape="$(jq -r '.box.instance.shape // "?"' "${box_dir}/.box.json")"
cost_note="$(jq -r '.meta.costNote // "?"' "${box_dir}/.box.json")"

echo "project: $project"
echo "host:    $host  ($shape)"
echo "cost:    $cost_note"
echo

# The remote configuration, written before the host is rented: the
# session and the remote commands both need it, and the session name
# carries the project and the host.
conf="$(hydrabox_host_write_config "${box_dir}/.box.json" "$project")" || {
    echo "error: could not write the host configuration" >&2
    exit 1
}

# The build's outcome, recorded as it goes. The report at the end
# says what happened, and the exit status says whether it worked.
build_status="not run"
build_rc=0
started=""

# The flag the nested calls carry.
#
# The nested calls need "--confirm" passed explicitly, because the
# framework consumes it into a variable that does not survive into
# the next process.
#
# A dry run says so instead. Without this, "hb build --dry-run"
# would rent a real host: the rent was told --confirm whatever the
# dry run said, and a build host that is not destroyed is a bill
# that keeps arriving.
if $CONFIRM; then
    confirm_flag=(--confirm)
else
    confirm_flag=(--dry-run)
fi

# --- 1. rent ----------------------------------------------------------

echo "── 1. rent ──────────────────────────────────────────────"
if ! "$g_path" rent "$host" "${confirm_flag[@]}"; then
    echo "error: could not rent the host" >&2
    exit 1
fi

# --- 2. wait ---------------------------------------------------------

echo
echo "── 2. wait ──────────────────────────────────────────────"
if ! "$g_path" remote test --wait; then
    echo "error: the host never answered ssh" >&2
    # The host was rented, so it must be released, whatever went
    # wrong. A host that is left running because the build failed is
    # exactly the outcome this lifecycle exists to prevent.
    "$g_path" release "$host" "${confirm_flag[@]}" || true
    exit 1
fi

# --- 3. sync ---------------------------------------------------------

echo
echo "── 3. sync ──────────────────────────────────────────────"
# What is not synced is the project's own answer: the type of the
# project says which of its build directories holds the rubbish and
# which holds the thing that was built.
remote_ignore="$(hydrabox_project_type_ignore "$(hydrabox_project_type "$project")")"
if ! REMOTE_IGNORE="$remote_ignore" "$g_path" remote sync "${confirm_flag[@]}"; then
    echo "error: could not start the sync session" >&2
    "$g_path" release "$host" "${confirm_flag[@]}" || true
    exit 1
fi

# --- 4. prep ---------------------------------------------------------

echo
echo "── 4. convert ────────────────────────────────────────────"
# The host is converted into a Hydra host: its OS is replaced with
# NixOS, and Hydra is put on it.
#
# This is not a prep — there is no toolchain to install, because the
# host's own configuration declares what it has. The conversion is
# destructive and it takes a while: it writes a NixOS image over the
# boot disk, relaunches the instance against the written disk, and
# then rebuilds the host with the Hydra configuration.
#
# A host that is already NixOS is left alone: the conversion is only
# done when the host is not NixOS yet.
if hb remote exec -- "test -e /etc/NIXOS" 2>/dev/null; then
    echo "  the host is already NixOS — not converting it again"
else
    convert_args=("--host=$host")
    $CONFIRM && convert_args+=(--confirm)
    $DRYRUN && convert_args+=(--dry-run)

    if ! "$g_path" convert "${convert_args[@]}"; then
        echo "error: the host could not be converted" >&2
        "$g_path" release "$host" "${confirm_flag[@]}" || true
        exit 1
    fi

    # The conversion relaunches the instance, so the host is at a new
    # address. The remote configuration is rewritten with it.
    if ! "$g_path" host-select "$host" --confirm; then
        echo "error: could not find the host's new address" >&2
        "$g_path" release "$host" "${confirm_flag[@]}" || true
        exit 1
    fi
fi

# --- 5. build --------------------------------------------------------

echo
echo "── 5. build ─────────────────────────────────────────────"
started="$(date +%s)"

# The build is the project's own mechanism when it has one — a
# justfile, a Makefile — because a project that has a build system
# knows how to build itself, and the type's mise task is only a
# guess about its shape. A project with neither falls back to the
# type's task, which a project's own mise.toml can replace.
#
# The command is worked out here, on this machine, because the
# project is here. The command runs on the host.
#
# The builds that go through Nix say so instead, and they are the
# two commands that ask for it: "hb build-flake" builds the
# project's own flake, and "hb build-nix" provides one and builds
# through it.
build_command="${HYDRABOX_BUILD_COMMAND:-$(hydrabox_build_command "$project")}"
echo "build:  $build_command"

# The build runs in the tmux session, so that a dropped ssh does not
# kill it: a thirty-minute build must not die because a laptop slept.
#
# The status is written to a file, because the ssh that starts the
# build returns immediately — the build is still running long after
# it does, and its exit status is what the report needs.
session="${HYDRABOX_SESSION:-HydraBox}"
remote_path="$(hydrabox_host_project_dir "$project")"

# The old status is cleared first.
#
# The status file is in the project's tree, so it comes home over the
# session — and the next build would read the last build's status and
# think it had already finished. A build that takes eight seconds
# because it read the previous run's exit code is a build that never
# ran.
"$g_path" remote exec -- rm -f "$remote_path/.build.status" 2>/dev/null || true

# The build runs under mise.
#
# The tools are installed by the prep, through mise, and mise puts
# them in its own directory rather than on the PATH. A build that
# runs outside mise's environment cannot see them: "make: go: No such
# file or directory" is what a Go project says when the compiler is
# installed but not on the PATH.
#
# So the build is run with "mise exec", which is the environment the
# tools were installed into. It is the same thing hb does for itself.
#
# The task runs in the project.
#
# A task is run in the directory of the config that defines it, and
# the build task is defined in the type's config — which lives in
# /etc/mise. So "mise run build" would build in / and not find the
# project at all.
#
# The task says where it belongs instead: the prep writes the type's
# config with the project's path in the task's run line, so the
# command is "cd <project> && cargo build". That is not the same as
# "mise run -C", which only applies to tasks in project config.
#
# The tasks that are not mise tasks — "just build", "make build" —
# are run in the shell's directory, which is the project already.
"$g_path" remote exec -- \
    "tmux new-session -d -s '$session' 'cd $remote_path && mise exec -- $build_command > $remote_path/_build.log 2>&1; echo EXIT=\$? > $remote_path/.build.status; sleep 3600'" || true

# Watch for the status file the build writes when it finishes. The
# build itself is not waited on over ssh — the session returns
# immediately, and the status is polled here.
#
# The build's output goes to _build.log in the project's tree, so
# that it comes home over the session along with the artefact. That
# is where the answer to "why did it fail" is, and it is the same
# place talos-build keeps it.
echo "build:  running in tmux session '$session'"
echo "build:  attach with: ssh <host> -t 'tmux attach -t $session'"
echo "build:  log: _build.log (in the project, once it is home)"

waited=0
build_rc=1
while [[ $waited -lt "${HYDRABOX_BUILD_TIMEOUT:-3600}" ]]; do
    status_line="$("$g_path" remote exec -- cat "$remote_path/.build.status" 2>/dev/null || true)"
    if [[ "$status_line" == *"EXIT="* ]]; then
        build_rc="$(echo "$status_line" | sed -n 's/.*EXIT=\([0-9]*\).*/\1/p')"
        build_rc="${build_rc:-1}"
        break
    fi
    sleep 5
    waited=$(( waited + 5 ))
    [[ $(( waited % 30 )) -eq 0 ]] && echo "build:  still running (${waited}s)"
done

if [[ $build_rc -ne 0 ]]; then
    build_status="failed"
    echo "build:  FAILED (rc=$build_rc)"
    # The last of the log, while the host is still there. The whole
    # of it comes home with the session, but the tail is what says
    # why, and saying it now saves a second trip.
    echo
    echo "build:  the last of the log:"
    "$g_path" remote exec -- tail -n 25 "$remote_path/_build.log" 2>/dev/null | sed 's/^/  /'
    echo
else
    build_status="ok"
    echo "build:  ok"
fi

elapsed="$(($(date +%s) - started))"

# --- 6. release ------------------------------------------------------

echo
echo "── 6. release ───────────────────────────────────────────"
release_args=()
$KEEP && release_args+=(--keep)
$PARK && release_args+=(--park)
if [[ ${#release_args[@]} -gt 0 ]]; then
    "$g_path" release "$host" "${release_args[@]}"
else
    "$g_path" release "$host" "${confirm_flag[@]}"
fi
release_rc=$?

# --- 7. report -------------------------------------------------------

echo
echo "── report ───────────────────────────────────────────────"
echo "project: $project"
echo "host:    $host  ($shape)"
echo "build:   $build_status  (${elapsed}s)"
echo "cost:    $cost_note"

if [[ $build_status != "ok" ]]; then
    echo
    echo "the build failed. the host has been released."
    exit 1
fi

if $KEEP; then
    echo
    echo "the host is still running, and still costing:"
    echo "  $cost_note"
    echo "release it with: hb release $host --confirm"
elif $PARK; then
    echo
    echo "the host is parked: snapshotted and stopped."
else
    echo
    echo "the host is destroyed."
fi

exit $release_rc
