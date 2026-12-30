#!/usr/bin/env bash
# `"$g_path" box release` — release the build host.
#
# The default is to **park** it: snapshot the disk, then terminate the
# server. The snapshot is an image, so it outlives the server and
# keeps the nix store — the artefacts it built and the substituted
# paths they depend on — so the next build starts warm.
#
# The server is terminated rather than stopped, because a stopped
# server is still billed. A snapshot is cheaper to keep than a
# server, and it is what is actually wanted: the store.
#
# This is the difference from buildbox, which destroys its host. That
# is right for a build host: the artefact comes home over the
# session, and the host has nothing worth keeping. A Hydra host has
# a store, and throwing it away means every build starts by fetching
# gigabytes from the binary cache again.
#
# With --destroy the host is deleted without a snapshot, and with
# --keep it is left running.
#
# Usage:
#   "$g_path" box release                  ; park the default host
#   "$g_path" box release <name>           ; park this box
#   "$g_path" box release --destroy        ; delete it, keeping no snapshot
#   "$g_path" box release --keep           ; leave it running
#   "$g_path" box release --confirm        ; do it for real
#
# The session is terminated before the box goes. A two-way mutagen
# session that outliving its host fails on every scan, so the session
# is torn down first.

me "$BASH_SOURCE" #tradition

s_description="release the build host — parked by default, not destroyed"
s_usage=\
"
$breadcrumbs              ; park the default host
$breadcrumbs <name>       ; park this box
$breadcrumbs --destroy     ; delete it instead of parking
$breadcrumbs --keep       ; leave it running
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"

default_host="${HB_HOST:-hydra.hcloud}"

KEEP=false
DESTROY=false
want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep)   KEEP=true ;;
        --destroy) DESTROY=true ;;
        # --park is what the default does, so it is accepted and
        # ignored: it says the same thing, and saying it should not
        # be an error.
        --park)   ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
        *) want="$1" ;;
    esac
    shift
done

host="${want:-$default_host}"
box_dir="${boxes_dir}/${host}"

# The box's directory is absolute.
#
# The paths built from it are read by the tools, and mise resolves a
# relative path against MISE_CD — not against the working directory the
# tool was given. So a relative path here is a path that is looked for
# in the wrong place, and the command it fails in says nothing,
# because the failure is swallowed.
#
# The estate's own host-select makes the path absolute for the same
# reason: "A relative path that ends in a dotfile trips the mise shim
# for jq". Here it is not only dotfiles — it is every relative path.
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"

if [[ ! -d "$box_dir" ]]; then
    echo "error: no such box: $host" >&2
    echo "  the boxes are in $boxes_dir" >&2
    exit 1
fi

cd "$box_dir" || exit 1

# The park, which is the default.
#
# The snapshot is taken first, from the running server, and the server
# is then terminated. The snapshot is an image, so it survives, and
# the nix store goes with it. The server does not: a stopped server
# is still billed, and a terminated one is not.
if ! $KEEP && ! $DESTROY; then
    provider="$(jq -r '.box.provider // empty' "${box_dir}/.box.json")"

    echo
    echo "park:    snapshotting"
    snapshot_args=(--create)
    $CONFIRM && snapshot_args+=(--confirm)
    $DRYRUN && snapshot_args+=(--dry-run)

    "$g_path" bashaform "$provider" snapshot "${snapshot_args[@]}" || {
        echo "error: could not snapshot the host — it is still running" >&2
        exit 1
    }

    echo
    echo "park:    terminating the server"
    terminate_args=(--terminate)
    $CONFIRM && terminate_args+=(--confirm)
    $DRYRUN && terminate_args+=(--dry-run)

    "$g_path" bashaform action "${terminate_args[@]}"
    rc=$?

    if [[ $rc -eq 0 ]] && $CONFIRM; then
        echo
        echo "parked:  the server is gone and its snapshot has the nix store in it."
        echo "         the next build starts warm, and costs only what the snapshot costs."
        echo "         '"$g_path" box resume' makes a server from the snapshot again."
    fi
    exit $rc
fi

# The keep: the host is left running, for the next build.
if $KEEP; then
    echo
    echo "kept:    the host is still running, and still costing."
    exit 0
fi

# The destroy.
echo
echo "destroy: the host"
destroy_args=()
$CONFIRM && destroy_args+=(--confirm)
$DRYRUN && destroy_args+=(--dry-run)

# The terminate action is provider-neutral: bashaform's action command
# reads the provider out of the box and dispatches to it. On Hetzner
# the disk is the server's own, so the server and its disk go
# together — which is what a disposable host wants.
"$g_path" bashaform action --terminate "${destroy_args[@]}"
exit $?
