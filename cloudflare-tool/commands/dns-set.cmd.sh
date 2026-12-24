#!/usr/bin/env bash
# `hb cloudflare dns-set` — change one record.
#
# The record is created if it is not there, and updated if it is. Only
# the record named is touched: the zone carries three MX records, an
# SPF record and a DKIM key, and they are the estate's.
#
# Usage:
#   hb cloudflare dns-set --name=hydra.angelic.cloud --content=1.2.3.4
#   hb cloudflare dns-set --name=hydra.angelic.cloud --content=1.2.3.4 --proxied
#   hb cloudflare dns-set --name=hydra.angelic.cloud --content=1.2.3.4 --type=A

me "$BASH_SOURCE" #tradition

s_description="set one DNS record"
s_usage=\
"
$breadcrumbs --name=<name> --content=<address>  ; set the record
$breadcrumbs --name=<name> --content=<address> --proxied  ; set it, through Cloudflare
$breadcrumbs --name=<name> --content=<address> --type=A   ; the record's type
"

$METADATAONLY && return

# shellcheck source=../lib/cloudflare.sh
source "${my_dir}/../lib/cloudflare.sh"

name=""
content=""
record_type="A"
proxied=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --name=*) name="${1#--name=}" ;;
        --content=*) content="${1#--content=}" ;;
        --type=*) record_type="${1#--type=}" ;;
        --proxied) proxied="--proxied" ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
    esac
    shift
done

if [[ -z "$name" ]]; then
    echo "error: --name is required" >&2
    exit 1
fi

if [[ -z "$content" ]]; then
    echo "error: --content is required" >&2
    exit 1
fi

args=(dns-set "--name=${name}" "--content=${content}" "--type=${record_type}")
[[ -n "$proxied" ]] && args+=("$proxied")

cloudflare_run "${args[@]}"
