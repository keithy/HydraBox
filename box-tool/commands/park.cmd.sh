#!/usr/bin/env bash
# `"$g_path" box park` — park the build host.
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
# This is the default release. `"$g_path" box release` parks, and
# `"$g_path" box release --destroy` deletes without keeping a snapshot.
#
# Usage:
#   "$g_path" box park                  ; park the default host
#   "$g_path" box park <name>           ; park this box
#   "$g_path" box park --confirm        ; do it for real
#   "$g_path" box park --keep=2         ; keep two snapshots, drop the rest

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

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"

default_host="${HB_HOST:-hydra.hcloud}"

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
provider="$(jq -r '.box.provider // empty' "${box_dir}/.box.json")"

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
    echo "         '"$g_path" box resume' makes a server from the snapshot again."
fi

exit $rc
