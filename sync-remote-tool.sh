#!/usr/bin/env bash
# sync-remote-tool.sh — copy buildbox's remote-tool into hydrabox.
#
# HydraBox borrows buildbox's remote-tool: the ssh plumbing, the box
# model adapter, and the file-sync. It is copied rather than
# submoduled, because remote-tool has no home of its own — it lives
# inside buildbox, where it was written — and giving it one would
# mean refactoring a working, tested tool for the sake of a second
# user.
#
# The cost of copying is drift, and the cost of drift is a bug fixed
# in one tool and not the other. So the copy is a *script*, and
# running it is a deliberate act: it takes buildbox's remote-tool,
# renames it for hydrabox, and leaves hydrabox's own additions alone.
#
# What stays hydrabox's:
#
#   lib/hydra.sh   — the Hydra account, the trigger, the status.
#                    There is nothing to buildbox about it: buildbox
#                    does not drive Hydra.
#
# Usage:
#   ./sync-remote-tool.sh          ; copy it
#   ./sync-remote-tool.sh --check  ; say whether it is in step
#
# The buildbox checkout is beside this one, at ../BuildBox, unless
# BUILDBOX_DIR says otherwise.

set -euo pipefail

# The script sits at the root of the hydrabox checkout.
script_dir="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd -P)"
hydrabox_dir="${HYDRABOX_DIR:-$script_dir}"

# The buildbox checkout is a sibling of this one, unless BUILDBOX_DIR
# says otherwise.
buildbox_dir="${BUILDBOX_DIR:-}"
if [[ -z "$buildbox_dir" ]]; then
    buildbox_dir="$(cd -- "$hydrabox_dir/../BuildBox" 2>/dev/null && pwd -P || true)"
fi
if [[ -z "$buildbox_dir" ]]; then
    buildbox_dir="$hydrabox_dir/../BuildBox"
fi

remote_tool="remote-tool"

check_only=false
[[ "${1:-}" == "--check" ]] && check_only=true

if [[ ! -d "$buildbox_dir/$remote_tool" ]]; then
    echo "error: no buildbox remote-tool at $buildbox_dir/$remote_tool" >&2
    exit 1
fi

echo "from: $buildbox_dir/$remote_tool"
echo "  to: $hydrabox_dir/$remote_tool"

# The files that make up remote-tool. Everything except hydrabox's own
# additions is taken from buildbox.
while IFS= read -r file; do
    relative="${file#"$buildbox_dir/$remote_tool/"}"

    # What hydrabox does not take.
    #
    # lib/hydra.sh is hydrabox's own — buildbox does not drive Hydra.
    #
    # The rest are buildbox's build shapes, and hydrabox has none of
    # them: the host is converted to NixOS rather than prepped with a
    # mise toolchain, so there is no prep-tool and no project type.
    # The build goes through a Hydra jobset, so there is no build
    # mechanism to work out and no development shell to write.
    #
    # commands/_default.cmd.sh is not taken either: the framework has
    # its own default action, and it lists the verbs better than a
    # hand-written one does.
    case "$relative" in
        lib/hydra.sh|lib/flake.sh|lib/mechanism.sh|commands/_default.cmd.sh)
            continue
            ;;
    esac

    target="$hydrabox_dir/$remote_tool/$relative"

    if $check_only; then
        # The same file, with the names changed — the comparison has to
        # be made between the two as they would be, not as they are.
        renamed="$(mktemp)"
        trap 'rm -f "$renamed"' EXIT
        # The same rename the copy applies, so that the comparison is
        # between the two as they would be, and not as they are.
        sed -e 's/BUILDBOX/HYDRABOX/g' \
            -e 's/BuildBox/HydraBox/g' \
            -e 's/buildbox/hydrabox/g' \
            "$file" > "$renamed"

        if [[ ! -f "$target" ]]; then
            echo "  MISSING  $relative"
        elif diff -q "$renamed" "$target" >/dev/null 2>&1; then
            echo "  same     $relative"
        else
            echo "  DIFFERS  $relative"
        fi
        continue
    fi

    mkdir -p "$(dirname "$target")"

    # The rename: buildbox's names become hydrabox's. The variables
    # and the functions; the prose follows, because a comment that
    # says "buildbox" in a file called hydrabox is a lie.
    sed -e 's/BUILDBOX/HYDRABOX/g' \
        -e 's/BuildBox/HydraBox/g' \
        -e 's/buildbox/hydrabox/g' \
        "$file" > "$target"

    echo "  copied   $relative"
done < <(find "$buildbox_dir/$remote_tool" -type f | sort)

if $check_only; then
    exit 0
fi

echo
echo "done. hydrabox's own additions are untouched:"
echo "  $remote_tool/lib/hydra.sh"
