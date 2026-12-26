#!/usr/bin/env bash
# update — update a running box's configuration.
#
# The box's tree is copied to it and the box rebuilds itself from it.
# The tree is at /etc/nixos on the box, with the flake beside the
# modules, so the rebuild is a nixos-rebuild against a local flake —
# and root is a trusted user, so it can run one.
#
# Four steps, in order:
#
#   1. Cook the tree. The templates are rendered from the
#      environment, so the secrets in the tree are current.
#   2. Copy the tree to the box. The templates are left behind: a
#      template is the source of a cooked file, and a box's
#      configuration directory must not carry one, because the layer
#      crawler imports every .nix file it finds and Nix cannot parse
#      bash-tpl syntax.
#   3. Rebuild. nixos-rebuild switch, on the box, against the tree
#      that was just copied there.
#   4. Reboot, if asked. The rebuild is otherwise live: the new
#      configuration is applied without the box going down.
#
# This is a configuration update, not a system update. A new
# operating system — a new kernel, a new disk layout — comes from a
# conversion, because the box is replaced rather than changed.
#
# Usage:
#   hb update                 ; update the default box
#   hb update <name>          ; update this box
#   hb update --reboot        ; reboot after the rebuild
#   hb update --confirm       ; do it for real

me "$BASH_SOURCE" #tradition

s_description="update a running box's configuration"
s_usage=\
"
$breadcrumbs              ; update the default box
$breadcrumbs <name>       ; update this box
$breadcrumbs --reboot      ; reboot after the rebuild
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

# shellcheck source=../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"
# shellcheck source=../remote-tool/lib/cook.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/cook.sh"

boxes_dir="${g_dir}/boxes"

want=""
reboot=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --reboot) reboot=true ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
        *) want="$1" ;;
    esac
    shift
done

host="${want:-${HB_HOST:-hydra.hcloud}}"
box_dir="${boxes_dir}/${host}"

if [[ ! -d "$box_dir" ]]; then
    echo "error: no such box: $host" >&2
    echo "  the boxes are in $boxes_dir" >&2
    exit 1
fi

# The box's json is refreshed first, so the facts the templates read
# and the facts this command reads are the current ones.
hydrabox_cook_refresh "$box_dir" || exit 1

address="$(hydrabox_host_address "${box_dir}/.box.json")"
key="$(jq -r '.ssh.keyFile // empty' "${box_dir}/.box.json" 2>/dev/null)"
key="${key/#\~/$HOME}"

if [[ -z "$address" ]]; then
    echo "error: no address for $host" >&2
    echo "  the box is not running, or the address was not written down" >&2
    exit 1
fi

if [[ ! -f "$key" ]]; then
    echo "error: no such key: $key" >&2
    exit 1
fi

tree="$(hydrabox_cook_tree "$box_dir")"

if [[ ! -d "$tree" ]]; then
    echo "error: the box has no tree: $tree" >&2
    exit 1
fi

# Which host in the flake this box is, and where the flake is in the
# tree — both from the box's model, so the update follows the box
# rather than assuming.
output="$(jq -r '.meta.nixosOutput // empty' "${box_dir}/.box.json" 2>/dev/null)"
[[ -z "$output" ]] && output="hydra"

config_path="$(jq -r '.meta.nixosConfig // empty' "${box_dir}/.box.json" 2>/dev/null)"
[[ -z "$config_path" ]] && config_path="ROOT/etc/nixos"

# The path on the box: the tree's paths are the system's paths, and
# the tree's root is the system's root.
box_config="${config_path#ROOT/}"

echo "box:     $host"
echo "address: $address"
echo "tree:    $tree"

if ! $CONFIRM; then
    echo
    echo "would update $host:"
    echo "  1. cook the tree, and copy it to the box"
    echo "  2. nixos-rebuild switch, on the box, from /${box_config}#${output}"
    if [[ "$reboot" == true ]]; then
        echo "  3. reboot the box"
    fi
    exit 0
fi

# --- 1. cook the tree -----------------------------------------------------

echo
echo "── 1. the tree ────────────────────────────────────────────"

# The tree is cooked in a copy, and the copy is what is copied. The
# templates are left in the tree, because the tree is the tree — and
# they are left out of the copy, because the copy is what goes on the
# box.
cook_dir="$(mktemp -d -t hydrabox-update.XXXXXX)"
trap 'rm -rf "$cook_dir"' EXIT

cp -R "$tree/." "$cook_dir/"

hydrabox_cook_render "$cook_dir" "${box_dir}/.box.json" || exit 1

cook_infix="$(jq -r '.cook.infix // "-tmpl."' "${box_dir}/.box.json" 2>/dev/null)"
find "$cook_dir" -name "*${cook_infix}*" -delete

tar -C "$cook_dir" -cf - . 2>/dev/null | gzip > "${cook_dir}.tar.gz"

# --- 2. copy it to the box ------------------------------------------------

echo
echo "── 2. the box ─────────────────────────────────────────────"

if ! scp -q -i "$key" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "${cook_dir}.tar.gz" "root@${address}:/root/hydrabox-update.tar.gz"; then
    echo "error: could not copy the tree to the box" >&2
    exit 1
fi

rm -f "${cook_dir}.tar.gz"

# The tree goes to the system's root, because the tree's paths are the
# system's paths. The configuration lands at /etc/nixos, where the
# flake is beside the modules, and the credentials land at
# /etc/cloudflared.
#
# Only the configuration is replaced, because the rest of the tree is
# the box's, and the box owns it now.
ssh -q -i "$key" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "root@${address}" "
        set -e
        rm -rf /$box_config
        mkdir -p /$box_config
        tar -C / -xzf /root/hydrabox-update.tar.gz
        rm -f /root/hydrabox-update.tar.gz
        ls -la /$box_config
    " >/dev/null 2>&1

echo "  the tree is on the box, at /$box_config"

# --- 3. rebuild -----------------------------------------------------------

echo
echo "── 3. the rebuild ─────────────────────────────────────────"

# The rebuild is on the box, against the tree that is on the box. It
# is a local flake, so no network is needed for the inputs once they
# are in the store — and the store is what the snapshot keeps.
#
# The output goes to a file rather than to a pipe: a pipe loses the
# exit status, and a failed rebuild that looks like a successful one
# is the worst outcome.
rebuild_log="/root/hydrabox-rebuild.log"

ssh -q -i "$key" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "root@${address}" "
        nixos-rebuild switch --flake /${box_config}#${output} > ${rebuild_log} 2>&1
    " >/dev/null 2>&1
rebuild_rc=$?

ssh -q -i "$key" \
    -o StrictHostKeyChecking=no \
    -o UserKnownHostsFile=/dev/null \
    "root@${address}" "tail -20 ${rebuild_log}" 2>/dev/null | tail -20

if [[ $rebuild_rc -ne 0 ]]; then
    echo
    echo "error: the rebuild failed" >&2
    echo "  the box is still running the old configuration" >&2
    echo "  ssh in and look at ${rebuild_log}" >&2
    exit 1
fi

echo "  the box is rebuilt"

# --- 4. reboot ------------------------------------------------------------

if [[ "$reboot" == true ]]; then
    echo
    echo "── 4. the reboot ──────────────────────────────────────────"

    # The connection dies as the box goes down, which is expected.
    ssh -q -i "$key" \
        -o StrictHostKeyChecking=no \
        -o UserKnownHostsFile=/dev/null \
        "root@${address}" "sync; (sleep 2 && reboot) >/dev/null 2>&1 &" >/dev/null 2>&1 || true

    echo "  rebooting"
fi
