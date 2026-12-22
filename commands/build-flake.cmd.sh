#!/usr/bin/env bash
# `hb build-flake` — build a project through its own Nix flake.
#
# The whole lifecycle, as `hb build` does it, except that the build
# is `nix build` and the host has Nix on it.
#
# A flake builds a project hermetically: the toolchain is the one the
# flake says, and the build does not see the machine it runs on. That
# is worth having when the point of the build is the artefact rather
# than the speed.
#
# The project brings its own flake. If it does not have one, this says
# so and points at `hb build-nix`, which provides one.
#
# Usage:
#   hb build-flake              ; the whole lifecycle
#   hb build-flake --keep       ; leave the host running afterwards
#   hb build-flake --park       ; snapshot and stop it afterwards
#   hb build-flake --host=<name>; use this host

me "$BASH_SOURCE" #tradition

s_description="build a project on a disposable build host, through its Nix flake"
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
# The type of the project, and what it says is not synced.
# shellcheck source=../prep-tool/lib/project.sh
source "${g_dir}/prep-tool/lib/project.sh"

project="${HB_PROJECT:-$PWD}"
project="$(cd "$project" 2>/dev/null && pwd -P)" || {
    echo "error: the project directory is not there: ${HB_PROJECT:-$PWD}" >&2
    exit 1
}

# A project with no flake of its own cannot be built through one.
#
# `hb build-nix` provides one: a development shell carrying the
# toolchain, with the project's own build running inside it. That is
# a different thing from what this does, and it is a worse one — the
# build is not hermetic — so it is a separate command and not a
# fallback.
if [[ ! -f "$project/flake.nix" ]]; then
    echo "error: this project has no flake.nix" >&2
    echo >&2
    echo "  'hb build-nix' provides one: a development shell with the" >&2
    echo "  toolchain, and the project's own build running inside it" >&2
    exit 1
fi

# The build is Nix's, and the host has Nix on it.
#
# The output is copied out of the store afterwards, because that is
# where a Nix build puts it: "nix build" leaves a "result" symlink
# pointing into /nix/store, and the store is not in the project's
# tree, so the artefact would stay on the host and the host is about
# to be destroyed.
#
# The copy goes into _out/, which is where the artefact comes home
# to.
export HYDRABOX_BUILD_COMMAND="nix build && cp -rL result _out"
export HYDRABOX_PREP_NIX=true

# The flags go on to `hb build`, which does the lifecycle.
#
# They are taken from the original arguments rather than from "$@",
# because the option parser has been through those: what is left is
# the command's own arguments, and --dry-run and --keep would be lost
# with it.
build_flags=()
if [[ "${#HYDRABOX_ARGV[@]}" -gt 1 ]]; then
    build_flags=("${HYDRABOX_ARGV[@]:1}")
fi

exec "$g_path" build "${build_flags[@]}"
