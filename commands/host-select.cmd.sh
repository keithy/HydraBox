#!/usr/bin/env bash
# `"$g_path" host-select` — choose the build host, and write the configuration.
#
# The host sub-suite needs to know two things: where the host is, and
# what is synced to it.
#
#   REMOTE_TARGET='root@<host>:<path>'
#
# The hosts are boxes — the same box.pkl model every box in the estate
# uses — so something has to translate. This command is that
# translation: it reads the box model and writes the configuration
# into config/, where the framework finds and sources it.
#
# With no box named, it lists the hosts that can be chosen. With one
# named, it resolves that box and writes the configuration. The
# listing and the choice are one command because they are one
# decision: which host is this build going to run on.
#
# Not naming a box is not "use the default" — it is "show me what
# there is". A default chosen on the operator's behalf would make the
# choice silent, and a build host is priced by the hour.
#
# Usage:
#   "$g_path" host-select                    ; list the hosts
#   "$g_path" host-select <name>             ; choose this host
#
# The project is $HB_PROJECT, or the current directory.

me "$BASH_SOURCE" #tradition

s_description="choose the build host, and write the configuration"
s_usage=\
"
$breadcrumbs              ; list the hosts
$breadcrumbs <name>       ; choose this host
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

# The project whose tree is synced to the host.
project="${HB_PROJECT:-$PWD}"
project="${project/#\~/$HOME}"

# A box may be named, or not.
#
# Not naming one is not "use the default" — it is "show me what there
# is". The choice of host is a decision, and an unasked-for default
# would make it silently. A build that needs a host and has none
# resolves one itself, where the rule can be stated in one place.
want=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        -*) echo "error: unknown option: $1" >&2; exit 2 ;;
        *)  want="$1" ;;
    esac
    shift
done

# list_hosts() — the catalogue.
#
# Read from the committed .box.json, so it works without pkl and
# without any provider credentials: this is a catalogue, not a query
# against a cloud.
list_hosts ()
{
    local dir name json provider shape arch size cost
    for dir in "$boxes_dir"/*/ ; do
        [[ -f "$dir/.box.json" ]] || continue
        name="${dir%/}"; name="${name##*/}"
        json="$dir/.box.json"

        provider="$(jq -r '.box.provider // "?"' "$json" 2>/dev/null)"
        shape="$(jq -r '.box.instance.shape // "?"' "$json" 2>/dev/null)"
        arch="$(jq -r '.meta.arch // "?"' "$json" 2>/dev/null)"
        size="$(jq -r '.meta.size // "?"' "$json" 2>/dev/null)"
        cost="$(jq -r '.meta.costNote // ""' "$json" 2>/dev/null)"

        printf "%-28s %-9s %-10s %s/%s\n" "$name" "$provider" "$shape" "$arch" "$size"
        [[ -n "$cost" ]] && printf "%-28s   %s\n" "" "$cost"
    done
}

# No host named: list them. The list is the answer to "which host",
# and choosing one is the next step, not this one.
if [[ -z "$want" ]]; then
    echo "build hosts in $boxes_dir"
    echo
    list_hosts
    exit 0
fi

host="$want"
box_dir="${boxes_dir}/${host}"
# The box dir is absolute. A relative path that ends in a dotfile
# trips the mise shim for jq — "jq: open boxes/x/.box.json: no such
# file or directory", for a file that is there. The shim is not
# HydraBox's to fix, so the path is made absolute rather than worked
# around.
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"
box_json="${box_dir}/.box.json"

if [[ ! -f "$box_json" ]]; then
    echo "error: no build host named '$host'" >&2
    echo "  looked in $boxes_dir" >&2
    echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
    exit 1
fi

conf="$(hydrabox_host_write_config "$box_json" "$project")" || {
    echo "error: could not write the host configuration for '$host'" >&2
    exit 1
}

remote="$(hydrabox_host_project_dir "$project")"
target="$(hydrabox_host_ssh_target "$box_json")"

echo "host:    $host"
echo "project: $project"
echo "ssh:     $target"
echo "remote:  $remote"
echo "config:  $conf"
