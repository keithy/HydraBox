#!/usr/bin/env bash
# `hb build-nix` — build a project through a flake HydraBox provides.
#
# The whole lifecycle, as `hb build` does it, except that the build
# runs inside a Nix development shell.
#
# The flake is a toolchain, not a package. It says which compiler the
# project wants, and the build itself is still the project's own — the
# same command `hb build` would run, run inside the shell:
#
#     nix develop --command cargo build --release
#
# The reason for the distinction is that a flake with a package
# builds the project hermetically, and that takes knowing the project:
# its name, its version, its dependencies, how it is laid out. There
# is no generic answer — a Rust project and a Go project are built in
# completely different ways — so a generic flake cannot build the
# project, only provide for it.
#
# A project with a flake of its own keeps it: the flake is written
# only when the project has none, and `hb build-flake` builds through
# that one instead.
#
# Usage:
#   hb build-nix                ; the whole lifecycle
#   hb build-nix --keep         ; leave the host running afterwards
#   hb build-nix --park         ; snapshot and stop it afterwards
#   hb build-nix --host=<name>  ; use this host

me "$BASH_SOURCE" #tradition

s_description="build a project on a disposable build host, inside a Nix development shell"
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
source "${BUILDBOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"
# shellcheck source=../remote-tool/lib/mechanism.sh
source "${BUILDBOX_LIB:-${g_dir}/remote-tool/lib}/mechanism.sh"
# The flake, when the project has not got one.
# shellcheck source=../remote-tool/lib/flake.sh
source "${BUILDBOX_LIB:-${g_dir}/remote-tool/lib}/flake.sh"
# The type of the project: the flake's toolchain comes from it.
# shellcheck source=../prep-tool/lib/project.sh
source "${g_dir}/prep-tool/lib/project.sh"

project="${BB_PROJECT:-$PWD}"
project="$(cd "$project" 2>/dev/null && pwd -P)" || {
    echo "error: the project directory is not there: ${BB_PROJECT:-$PWD}" >&2
    exit 1
}

# The type, which says what the shell carries.
project_type="$(HydraBox_project_type "$project")"

# The flake, if the project has not got one.
#
# It is written into the project, and so it is synced out to the host
# with everything else — the shell is there when the build starts.
if [[ -f "$project/flake.nix" ]]; then
    echo "flake:  the project has its own — leaving it alone"
else
    HydraBox_flake_write "$project" "$project_type" || {
        echo "error: could not write the flake" >&2
        exit 1
    }
    echo "flake:  written for a $project_type project: $project/flake.nix"
fi

# The build is the project's own, run inside the shell.
#
# The command is worked out here, because the project is here, and it
# runs on the host inside the shell — so the toolchain is Nix's and
# the build is the project's.
build_command="$(HydraBox_build_command "$project")"
export BUILDBOX_BUILD_COMMAND="nix develop --command $build_command"
export BUILDBOX_PREP_NIX=true

# The flags go on to `hb build`, which does the lifecycle.
#
# They are taken from the original arguments rather than from "$@",
# because the option parser has been through those: what is left is
# the command's own arguments, and --dry-run and --keep would be lost
# with it.
build_flags=()
if [[ "${#BUILDBOX_ARGV[@]}" -gt 1 ]]; then
    build_flags=("${BUILDBOX_ARGV[@]:1}")
fi

exec "$g_path" build "${build_flags[@]}"
