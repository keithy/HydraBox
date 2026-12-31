#!/usr/bin/env bash
# cloudflare-tool/commands/publish.cmd.sh — publish a box's name.
#
# The box is published under a name, and Cloudflare's edge carries the
# traffic to it. The name has to resolve — a proxied CNAME at the
# tunnel's address — and this makes it so.
#
# This is the Cloudflare plugin's own command. The box's model says
# which publication option it uses — meta.publication — and this
# refuses a box that does not use this one, because publishing a
# Cloudflare tunnel for a box that is published some other way would
# be publishing the wrong thing.
#
# The box is named by --host, then by HB_HOST, then by the box you are
# standing in. There is no default: a command that guesses a box is a
# command that acts on the wrong machine.

me "$BASH_SOURCE"

s_description="publish a box's name, through the Cloudflare tunnel"
s_usage=\
"
$breadcrumbs                    ; publish the box in this directory
$breadcrumbs --host=<name>      ; publish that box
"

$METADATAONLY && return

# shellcheck source=../../remote-tool/lib/host.sh
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"

host=""
while [[ $# -gt 0 ]]; do
    case "$1" in
    --host=*) host="${1#--host=}" ;;
    esac
    shift
done

box_dir="$(hydrabox_host_resolve "$host")" || {
    echo "error: which box? --host=<name>, or stand in the box's directory" >&2
    exit 1
}

box_json="${box_dir}/.box.json"
if [[ ! -f "$box_json" ]]; then
    echo "error: no box model at ${box_json}" >&2
    exit 1
fi

# The option this box uses, and the one this command is.
publication="$(jq -r '.meta.publication // "direct"' "$box_json" 2>/dev/null)"
if [[ "$publication" != "cloudflare" ]]; then
    echo "error: this box is published by '${publication}', not by cloudflare" >&2
    exit 1
fi

# The name to publish.
hostname="$(jq -r '.meta.hydraSshHost // empty' "$box_json" 2>/dev/null)"
if [[ -z "$hostname" ]]; then
    echo "error: this box has no published ssh name (meta.hydraSshHost)" >&2
    exit 1
fi

publication_source "$publication" || exit 1

# The publish is a write, and the framework's --confirm is what says
# so. The option passes the flag on to the client.
publish_args=()
$CONFIRM && publish_args+=(--confirm)

publication_publish "$hostname" "${publish_args[@]}"
