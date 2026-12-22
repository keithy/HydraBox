#!/usr/bin/env bash
# `"$g_path" convert` — turn the build host into a Hydra host.
#
# Two steps, and they are in this order because the second needs the
# first:
#
#   1. **infect** — the host's OS is replaced with NixOS. The estate's
#      `nixos infect` does it, wrapping `elitak/nixos-infect`: it
#      writes a NixOS image over the boot disk, and relaunches the
#      instance against the written disk, because the partition table
#      changes under the running kernel and a reboot is not enough.
#
#   2. **rebuild** — HydraBox's configuration is pushed to the host's
#      /etc/nixos/configuration.nix and the host is rebuilt with it.
#      The rebuild is what installs Hydra, and the Hydra services come
#      up with the host.
#
# The configuration is the *host's*, not the project's. It says what
# the host is — a Hydra CI server — and not what it builds. The
# project's own flake is what Hydra builds.
#
# Usage:
#   "$g_path" convert                 ; convert the host
#   "$g_path" convert --channel=25.05 ; use this NixOS release
#   "$g_path" convert --confirm       ; do it for real
#
# This is destructive: it replaces the host's operating system.

me "$BASH_SOURCE" #tradition

s_description="convert the build host into a Hydra host — NixOS, with Hydra on it"
s_usage=\
"
$breadcrumbs              ; convert the host
$breadcrumbs --channel=<v> ; the NixOS release to install (default 25.05)
$breadcrumbs --confirm    ; do it for real
"

$METADATAONLY && return

if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi

boxes_dir="${HYDRABOX_BOXES:-${g_dir}/boxes}"
boxes_dir="${boxes_dir/#\~/$HOME}"

default_host="${HB_HOST:-hydra.lab}"

channel=""
want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --channel=*) channel="${1#--channel=}" ;;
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

# The NixOS release, from the box unless the caller says otherwise.
if [[ -z "$channel" ]]; then
    channel="$(jq -r '.meta.nixosChannel // "25.05"' "${box_dir}/.box.json")"
fi

echo "host:    $host"
echo "channel: nixos-$channel"

# --- 1. infect --------------------------------------------------------

echo
echo "── infect ────────────────────────────────────────────────"
echo "  this replaces the host's operating system with NixOS."

infect_args=(--host="$host" "--channel-version=$channel")
$CONFIRM && infect_args+=(--confirm)
$DRYRUN && infect_args+=(--dry-run)

# The nixbox is the estate's own tool for this. It is imported as a
# submodule rather than copied, and it is run from the box's
# directory, because it resolves the box from where it is run.
nixbox="${HYDRABOX_NIXBOX:-${g_dir}/nixbox}"

if [[ ! -d "$nixbox" ]]; then
    echo "error: nixbox is not there: $nixbox" >&2
    echo "  it is a submodule: git submodule update --init --recursive" >&2
    exit 1
fi

if ! "$nixbox/nixos" infect "${infect_args[@]}"; then
    echo "error: the conversion failed" >&2
    exit 1
fi

if ! $CONFIRM; then
    exit 0
fi

# --- 2. the configuration ---------------------------------------------

echo
echo "── configure ──────────────────────────────────────────────"

# The configuration goes to the host's /etc/nixos, and the host is
# rebuilt with it. The rebuild installs Hydra.
config_source="${g_dir}/nixos/configuration.nix"

if [[ ! -f "$config_source" ]]; then
    echo "error: no configuration to push: $config_source" >&2
    exit 1
fi

echo "pushing: $config_source"

# The configuration is written as a named file, and
# /etc/nixos/configuration.nix is made a symlink to it.
#
# That is the estate's convention — the same one the NixOS layers use
# — so that the configuration that is live is named, and the one that
# the conversion left behind is kept as configuration.orig.nix for
# reference.
#
# The file is written with a heredoc rather than a copy, because a
# copy from /dev/stdin reads a pipe and can truncate it.
if ! "$g_path" remote exec -- "mkdir -p /etc/nixos && cat > /etc/nixos/hydrabox.nix" < "$config_source"; then
    echo "error: could not push the configuration" >&2
    exit 1
fi

if ! "$g_path" remote exec -- "ln -sfn hydrabox.nix /etc/nixos/configuration.nix"; then
    echo "error: could not point the configuration at it" >&2
    exit 1
fi

echo
echo "── rebuild ────────────────────────────────────────────────"

# The rebuild goes through the nixbox, which proxies it to the host
# over the +nixos route. That route exists by now: the host is NixOS.
rebuild_args=(--host="$host")
$CONFIRM && rebuild_args+=(--confirm)
$DRYRUN && rebuild_args+=(--dry-run)

if ! "$nixbox/nixos" rebuild "${rebuild_args[@]}"; then
    echo "error: the rebuild failed" >&2
    exit 1
fi

echo
echo "converted: the host is NixOS, and Hydra is on it."
echo "           'hb build' puts a project's derivations through it."
exit 0
