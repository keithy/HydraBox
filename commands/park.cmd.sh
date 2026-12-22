#!/usr/bin/env bash
# `"$g_path" park` — park the build host.
#
# Snapshot the disk, then **terminate the server**. The snapshot is an
# image, so it outlives the server and keeps the nix store — the
# artefacts it built and the substituted paths they depend on — so the
# next build starts warm.
#
# The server is terminated rather than stopped, because a stopped
# server is still billed: it still costs money to keep, and it is
# still a server that something has to clean up eventually. A
# snapshot is cheaper to keep than a server, and it is what is
# actually wanted — the store.
#
# This is the default release. `"$g_path" release` parks, and
# `"$g_path" release --destroy` deletes without keeping a snapshot.
#
# Usage:
#   "$g_path" park                  ; park the default host
#   "$g_path" park <name>           ; park this box
#   "$g_path" park --confirm        ; do it for real
#   "$g_path" park --keep=2         ; keep two snapshots, drop the rest

me "$BASH_SOURCE" #tradition

s_description="park the build host — snapshotted, and the server terminated"
s_usage=\
"
$breadcrumbs              ; park the default host
$breadcrumbs <name>       ; park this box
$breadcrumbs --keep=<n>   ; keep n snapshots, drop the rest
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/boxes}"
boxes_dir="${boxes_dir/#\~/$HOME}"

default_host="${HB_HOST:-hydra.lab}"

keep=1
want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --keep=*) keep="${1#--keep=}" ;;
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

if [[ ! -d "$box_dir" ]]; then
    echo "error: no such box: $host" >&2
    echo "  the boxes are in $boxes_dir" >&2
    exit 1
fi

cd "$box_dir" || exit 1
provider="$(jq -r '.box.provider // empty' "${box_dir}/.box.json")"

# The session first, then the box. A two-way session outliving its
# host fails on every scan, and the scan is what makes the failure
# visible long after the build is over.
echo
echo "session: terminating"
"$g_path" remote sync --terminate --confirm 2>/dev/null || true

# The snapshot, then the terminate.
#
# The order matters: the snapshot is taken from the running server,
# and the server is then deleted. The snapshot is an image, so it
# survives.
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

# The snapshots are pruned after the server has gone, so that the
# newest is kept and the older ones do not accumulate.
if [[ $rc -eq 0 ]] && $CONFIRM; then
    echo
    echo "park:    pruning snapshots"
    "$g_path" bashaform "$provider" snapshot --prune "$keep" --confirm >/dev/null 2>&1 || true

    echo
    echo "parked:  the server is gone and its snapshot has the nix store in it."
    echo "         the next build starts warm, and costs only what the snapshot costs."
    echo "         '"$g_path" resume' makes a server from the snapshot again."
fi

exit $rc
