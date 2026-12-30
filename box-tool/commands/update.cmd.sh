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
# The ssh options — the keepalive and the timeouts.
#
# The rebuild is the longest quiet thing this tool does: it fetches a
# closure and builds a system without saying anything for minutes at a
# stretch. Without a keepalive, ssh does not notice that the
# connection has gone away, and the rebuild is killed half-way through
# activating the new system — which leaves the box with a half-written
# /etc and no boot entry for the new configuration.
#
# The library says the same thing about the install, and the install
# works because it goes through "hb remote exec", which uses these
# options. This command used a bare ssh, and it broke the box.
#
# shellcheck source=../remote-tool/lib/ssh.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/ssh.sh"

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"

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

# The ssh options, from the library: the keepalive and the timeouts.
#
# The rebuild below is the long quiet one, and it is the one that
# matters. The others are quick.
ssh_options=()
remote_ssh_options ssh_options "$key" || exit 1

if ! scp -q "${ssh_options[@]}" \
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
#
# ## The extraction takes neither the ownership nor the modes
#
# The tarball is made here, on the machine that is running the tool,
# and tar records what it finds: the ownership of the person running
# it, and the modes of the directories it archives.
#
# So the tarball carries that uid, and it carries the cook
# directory's own mode — which is 700, because mktemp makes it so.
#
# Extracting that over the box's root sets the ownership of what it
# lands on to an ordinary user, and sets the mode of / itself to
# 700. And a root that nobody but root can enter is not a root that
# services can work in: hydra-init runs psql as the postgres user,
# and the postgres user cannot get into / to reach it. So the
# activation fails, the rebuild fails with it, and the box is left
# half-way through the change.
#
# Both are refused at the extraction: --no-same-owner leaves the
# ownership to root, and --no-overwrite-dir leaves the modes of the
# directories that are already there. The tree brings files; the box
# keeps its own directories.
#
# The conversion already had this right, because nixos-anywhere copies
# the tree with --no-same-owner.
#
# The error is not swallowed. A command that fails silently is worse
# than one that fails loudly: the box is left in a state that has to
# be diagnosed from the outside, and the message that says what went
# wrong is the only thing that saves the diagnosis.
ssh -q "${ssh_options[@]}" \
    "root@${address}" "
        set -e
        rm -rf /$box_config
        mkdir -p /$box_config
        tar -C / -xzf /root/hydrabox-update.tar.gz --no-same-owner --no-overwrite-dir
        rm -f /root/hydrabox-update.tar.gz
        ls -la /$box_config
    " 2>&1 | sed 's/^/  /'

if [[ "${PIPESTATUS[0]}" != "0" ]]; then
    echo
    echo "error: could not copy the tree to the box" >&2
    exit 1
fi

echo "  the tree is on the box, at /$box_config"

# --- 3. rebuild -----------------------------------------------------------

echo
echo "── 3. the rebuild ─────────────────────────────────────────"

# The rebuild is on the box, against the tree that is on the box. It
# is a local flake, so no network is needed for the inputs once they
# are in the store — and the store is what the snapshot keeps.
#
# ## It is detached, and it has to be
#
# A rebuild is quiet for minutes at a stretch: it fetches a closure
# and builds a system without saying anything. The ssh that starts it
# will not last that long — the connection is dropped, ssh gives up,
# and the rebuild dies with it.
#
# And a rebuild that dies mid-activation is the worst outcome there
# is. The activation has already regenerated /etc, so the box is left
# with a half-written configuration, no boot entry for the new system,
# and every service failing with "Permission denied". The log stops
# mid-fetch with no error anywhere.
#
# So the rebuild is detached with setsid, which puts it in a new
# session with no controlling terminal: the ssh dies, and the rebuild
# does not. The exit status is written to a file, because that is the
# only thing that survives to write it, and the wait is by that file.
#
# This is the conversion's pattern — the install has the same shape
# and the same hazard, and it is detached the same way.
#
# The output goes to a file rather than to a pipe: a pipe loses the
# exit status, and a failed rebuild that looks like a successful one
# is the worst outcome.
rebuild_log="/root/hydrabox-rebuild.log"
rebuild_rc_file="/root/hydrabox-rebuild.rc"
rebuild_timeout="${HYDRABOX_REBUILD_TIMEOUT:-1800}"

ssh -q "${ssh_options[@]}" \
    "root@${address}" "
        set -e
        rm -f ${rebuild_log} ${rebuild_rc_file}
        cat > /root/hydrabox-rebuild.sh <<REBUILDER
#!/bin/sh
nixos-rebuild switch --flake /${box_config}#${output} > ${rebuild_log} 2>&1
echo \$? > ${rebuild_rc_file}
REBUILDER
        chmod +x /root/hydrabox-rebuild.sh
        setsid /root/hydrabox-rebuild.sh >/dev/null 2>&1 < /dev/null &
    " 2>&1 | sed 's/^/  /'

# The launch is allowed to fail, and the failure is reported.
#
# The framework runs with "set -euo pipefail", so a failing ssh inside
# a pipeline aborts the whole script — and the error was being
# swallowed by the redirect as well, so the update stopped at the
# rebuild and said nothing about why.
#
# That is worth being careful about: a command that fails silently is
# worse than one that fails loudly, because the box is left in a state
# that has to be diagnosed from the outside.
if [[ "${PIPESTATUS[0]}" != "0" ]]; then
    echo
    echo "error: could not start the rebuild on the box" >&2
    exit 1
fi

# And then wait for it, by the exit status file.
#
# The wait has a time, because a box left running is a bill that keeps
# arriving. If the rebuild has not finished by then, it is said so
# and the box is left alone.
echo "  rebuilding (this takes a while — the closure is fetched and the system built)"

waited=0
rebuild_rc=""
while [[ $waited -lt $rebuild_timeout ]]; do
    # The ssh is allowed to fail.
    #
    # The box is being rebuilt under it, and the activation restarts
    # sshd — so the connection fails while that happens, and the ssh
    # that starts the rebuild is gone. The framework runs with
    # "set -euo pipefail", and a failing ssh inside a command
    # substitution aborts the whole script. That is what it did: the
    # update stopped at the rebuild and said nothing more.
    #
    # So the failure is expected, and it is swallowed here. What is
    # being waited for is the file, not the connection.
    rebuild_rc="$(ssh -q "${ssh_options[@]}" \
        "root@${address}" "cat ${rebuild_rc_file} 2>/dev/null" 2>/dev/null | tr -d '[:space:]' || true)"
    [[ -n "$rebuild_rc" ]] && break
    sleep 10
    waited=$(( waited + 10 ))
done

if [[ -z "$rebuild_rc" ]]; then
    rebuild_rc=1
    echo
    echo "error: the rebuild did not finish in $(( rebuild_timeout / 60 )) minutes" >&2
    echo "  it may still be running: ssh in and look at ${rebuild_log}" >&2
fi

ssh -q "${ssh_options[@]}" \
    "root@${address}" "tail -20 ${rebuild_log}" 2>/dev/null | tail -20 || true

if [[ "$rebuild_rc" != "0" ]]; then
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
    ssh -q "${ssh_options[@]}" \
        "root@${address}" "sync; (sleep 2 && reboot) >/dev/null 2>&1 &" >/dev/null 2>&1 || true

    echo "  rebooting"
fi
