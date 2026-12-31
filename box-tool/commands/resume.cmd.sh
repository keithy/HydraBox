#!/usr/bin/env bash
# `"$g_path" box resume` — a build host again, from its snapshot.
#
# A parked host is a snapshot and no server: the server was
# terminated, because a stopped server is still billed. So resuming
# means making a new server from the snapshot — the same disk, with
# the nix store that was in it, at a **new address**.
#
# The address matters: the remote configuration is rewritten with it,
# so that the session and the ssh reach the new host.
#
# Usage:
#   "$g_path" box resume                 ; resume the default host
#   "$g_path" box resume <name>          ; resume this box
#   "$g_path" box resume --confirm       ; do it for real

me "$BASH_SOURCE" #tradition

s_description="resume a parked build host — a new server from its snapshot"
s_usage=\
"
$breadcrumbs              ; resume the default host
$breadcrumbs <name>       ; resume this box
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

want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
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

echo
echo "resume:  making a server from the snapshot"

# The launch, with a retry.
#
# There is often no capacity for the shape that was just parked — the
# one that was there is gone, and the pool is shared. So the launch is
# tried again, with a wait between the attempts, exactly as the rent
# does.
reify_args=(--reify)
$CONFIRM && reify_args+=(--confirm)
$DRYRUN && reify_args+=(--dry-run)

attempts="${HYDRABOX_LAUNCH_ATTEMPTS:-5}"
resumed=false

for attempt in $(seq 1 "$attempts"); do
    [[ $attempt -gt 1 ]] && echo "retrying the launch (attempt $attempt of $attempts)" >&2

    if "$g_path" bashaform "$provider" snapshot "${reify_args[@]}"; then
        resumed=true
        break
    fi

    [[ $attempt -lt $attempts ]] && sleep $(( attempt * 5 ))
done

if [[ $resumed != true ]]; then
    echo "error: could not resume the host" >&2
    echo "  the snapshot is still there: 'hb resume' will try again" >&2
    exit 1
fi

# The address is asked for again, because the new server is at a new
# one, and the remote configuration is rewritten with it.
echo
echo "address: waiting for the instance to get one"
address=""
for _ in 1 2 3 4 5 6 7 8 9 10 11 12; do
    address="$(cd "$box_dir" && "$g_path" bashaform action --ip 2>/dev/null | tail -1)"
    [[ "$address" == "NOTFOUND" || "$address" == "None" ]] && address=""
    [[ "$address" == hcloud:* || "$address" == Error:* ]] && address=""
    [[ -n "$address" ]] && break
    sleep 5
done

if [[ -z "$address" ]]; then
    echo "address: not yet — the build will wait for the host to answer" >&2
    exit 1
fi

echo "address: $address"

# The box's ssh_config and the remote configuration are both
# rewritten, so that ssh reaches the new server where it is.
# The publish is a write, and so it needs the confirm that the
# framework was given.
publish_args=()
$CONFIRM && publish_args+=(--confirm)

hydrabox_host_write_ssh_config "${box_dir}/.box.json" "$address" >/dev/null
# And the name is published, so that a client can find the box the
# way the model says it is published.
hydrabox_host_publish_ssh "${box_dir}/.box.json" "${publish_args[@]}" || true
hydrabox_host_write_config "${box_dir}/.box.json" "${HB_PROJECT:-$PWD}" "$address" >/dev/null

echo
echo "resumed: the host is back, at $address, with the store it had."
exit 0
