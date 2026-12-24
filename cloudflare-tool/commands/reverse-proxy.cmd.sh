#!/usr/bin/env bash
# `hb cloudflare reverse-proxy` — put a name in front of the box.
#
# The name is pointed at the box's address, through Cloudflare, so the
# interface is reached over TLS and the box's address is not published.
#
# The origin is the box's own address, read from the box's
# `box.ssh_config`. It is not asked for, because it changes every time
# the box is reified, and the point of reading it from the box is that
# it is never wrong by being stale.
#
# Usage:
#   hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud
#   hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud --origin=1.2.3.4
#   hb cloudflare reverse-proxy --vhost=hydra.angelic.cloud --off

me "$BASH_SOURCE" #tradition

s_description="put a name in front of the box, through Cloudflare"
s_usage=\
"
$breadcrumbs --vhost=<name>            ; point the name at the box
$breadcrumbs --vhost=<name> --origin=<address>  ; point it at this address
$breadcrumbs --vhost=<name> --off      ; take the name away
"

$METADATAONLY && return

# shellcheck source=../lib/cloudflare.sh
source "${my_dir}/../lib/cloudflare.sh"

vhost=""
origin=""
off=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --vhost=*) vhost="${1#--vhost=}" ;;
        --origin=*) origin="${1#--origin=}" ;;
        --off) off="--off" ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
    esac
    shift
done

if [[ -z "$vhost" ]]; then
    echo "error: --vhost is required" >&2
    exit 1
fi

args=(reverse-proxy "--vhost=${vhost}")

if [[ -n "$off" ]]; then
    args+=("$off")
elif [[ -n "$origin" ]]; then
    args+=("--origin=${origin}")
else
    # The origin is the box's own address, and the box's ssh_config is
    # where it is written down. Reading it here means the record is
    # never stale.
    #
    # shellcheck source=../../../remote-tool/lib/host.sh
    source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"

    boxes_dir="${HYDRABOX_BOXES:-${g_dir}/boxes}"
    boxes_dir="${boxes_dir/#\~/$HOME}"

    default_host="${HB_HOST:-hydra.lab}"
    box_dir="${boxes_dir}/${default_host}"

    if [[ ! -f "${box_dir}/.box.json" ]]; then
        echo "error: no such box: $default_host" >&2
        echo "  the boxes are in $boxes_dir" >&2
        exit 1
    fi

    origin="$(hydrabox_host_address "${box_dir}/.box.json" 2>/dev/null)" || {
        echo "error: the box's address is not known" >&2
        echo "  the box has not been rented, or it has been released" >&2
        exit 1
    }

    if [[ -z "$origin" ]]; then
        echo "error: the box's address is empty" >&2
        exit 1
    fi

    args+=("--origin=${origin}")
fi

cloudflare_run "${args[@]}"
