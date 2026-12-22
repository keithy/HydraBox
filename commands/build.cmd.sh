#!/usr/bin/env bash
# `hb build` — the whole lifecycle.
#
#   1. rent      create the build host
#   2. wait      for it to answer ssh
#   3. sync      the two-way mutagen session — source out, artefact home
#   4. convert   make it a Hydra host — NixOS, with Hydra on it
#   5. build     put the project's derivations through Hydra
#   6. release   park the host — ALWAYS, even when the build failed
#   7. report    what was built, where it is, what it cost
#
# The sync starts before the build, not after: the session carries the
# source out and the artefacts home, and it is the same session
# throughout.
#
# The release is not optional and it is not best-effort. A build host
# that is not released is a bill that keeps arriving, so the release
# runs even when the build failed — and both facts are reported. A
# build that failed and left a server running is the worst outcome,
# because it costs money and looks finished.
#
# The release parks rather than destroys: the host is snapshotted and
# the server is terminated, so the nix store survives and the next
# build starts warm. With --destroy the host is deleted outright, and
# with --keep it is left running.
#
# Usage:
#   hb build                  ; the whole lifecycle
#   hb build --keep           ; leave the host running afterwards
#   hb build --destroy        ; delete the host, keeping no snapshot
#   hb build --follow         ; tail the build log
#   hb build --host=<name>    ; use this host

me "$BASH_SOURCE" #tradition

s_description="build a project on a disposable build host"
s_usage=\
"
$breadcrumbs              ; the whole lifecycle
$breadcrumbs --keep       ; leave the host running afterwards
$breadcrumbs --destroy    ; delete the host, keeping no snapshot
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
# How Hydra is driven: the account, the project, the trigger.
# shellcheck source=../remote-tool/lib/hydra.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/hydra.sh"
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

# The Hydra account, the project and the jobset.
#
# The project is the one the jobset lives in, and the jobset is the
# project's own — ".jobsets" is the jobset that holds the jobsets a
# project declares.
hydra_user="${HYDRABOX_HYDRA_USER:-hydra}"
hydra_project="${HYDRABOX_HYDRA_PROJECT:-hydrabox}"
hydra_jobset="${HYDRABOX_HYDRA_JOBSET:-.jobsets}"

KEEP=false
PARK=false
DESTROY=false
FOLLOW=false
host="${default_host}"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep)   KEEP=true ;;
        --park)   PARK=true ;;
        --destroy) DESTROY=true ;;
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
if "$g_path" remote exec -- "test -e /etc/NIXOS" 2>/dev/null; then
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

# The build goes through Hydra.
#
# Hydra is not a build command: it is a queue. A project has jobsets,
# a jobset has builds, and the evaluator builds them. So putting a
# project's derivations through it is three steps, not one:
#
#   1. the account that owns the project exists
#   2. the project and its jobset exist
#   3. the jobset is triggered, and the build is watched
#
# The project's own flake is what Hydra builds. Nothing here says what
# the project is — the jobset says that, and the jobset is the
# project's own.
echo
echo "build:  hydra"

# The account. It is made if it is not there, and its roles are set
# if they are not right.
if ! hydrabox_hydra_ensure_user "$hydra_user"; then
    echo "error: could not make the Hydra account" >&2
    "$g_path" release "$host" "${confirm_flag[@]}" || true
    exit 1
fi

# The trigger, and then the watch.
#
# The trigger returns the builds it started, and the jobset's
# overview is polled until they are all finished. A build that failed
# is a build that failed: Hydra says so, and the exit status says so
# too.
if ! trigger_out="$(hydrabox_hydra_trigger "$hydra_project" "$hydra_jobset")"; then
    echo "error: could not trigger the jobset" >&2
    "$g_path" release "$host" "${confirm_flag[@]}" || true
    exit 1
fi

echo "build:  triggered: $trigger_out"

waited=0
build_rc=1
while [[ $waited -lt "${HYDRABOX_BUILD_TIMEOUT:-3600}" ]]; do
    status_json="$(hydrabox_hydra_status "$hydra_project" "$hydra_jobset" 2>/dev/null || true)"

    # The jobset's overview carries the counts: how many builds there
    # are, and how many of them have failed or been succeeded.
    total="$(printf '%s' "$status_json" | jq -r '.jobsets[]?.builds // 0' 2>/dev/null | head -1)"
    failed="$(printf '%s' "$status_json" | jq -r '[.jobsets[]? | select(.status == 2 or .status == 3)] | length' 2>/dev/null)"
    succeeded="$(printf '%s' "$status_json" | jq -r '[.jobsets[]? | select(.status == 0)] | length' 2>/dev/null)"

    if [[ -n "$total" ]] && [[ "$total" != "0" ]] && [[ "$succeeded" == "$total" ]]; then
        build_rc=0
        break
    fi
    if [[ -n "$failed" ]] && [[ "$failed" != "0" ]]; then
        build_rc=1
        break
    fi

    sleep 10
    waited=$(( waited + 10 ))
    [[ $(( waited % 60 )) -eq 0 ]] && echo "build:  still running (${waited}s)"
done

if [[ $build_rc -ne 0 ]]; then
    build_status="failed"
    echo "build:  FAILED"
    echo
    echo "build:  the jobset said:"
    printf '%s' "$status_json" | jq '.' 2>/dev/null | sed 's/^/  /'
else
    build_status="ok"
    echo "build:  ok"
fi

# --- 6. release ------------------------------------------------------

echo
echo "── 6. release ───────────────────────────────────────────"
release_args=()
$KEEP && release_args+=(--keep)
$PARK && release_args+=(--park)
$DESTROY && release_args+=(--destroy)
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
    echo "release it with: "$g_path" release $host --confirm"
elif $DESTROY; then
    echo
    echo "the host is destroyed, snapshot and all."
else
    echo
    echo "the host is parked: snapshotted, and the server terminated."
    echo "  its nix store goes with the snapshot, so the next build starts warm."
    echo "  '"$g_path" resume' makes a server from the snapshot again."
fi

exit $release_rc
