#!/usr/bin/env bash
# `hb cloudflare dns-list` — the records in the zone.
#
# Every record, and whether it is proxied. The zone carries the mail
# records as well as the web ones, and they are listed too — they are
# the estate's, and the point of listing them is so that a reader can
# see that they are there and are not being touched.
#
# Usage:
#   hb cloudflare dns-list
#   hb cloudflare dns-list --zone=angelic.cloud
#   hb cloudflare dns-list --json

me "$BASH_SOURCE" #tradition

s_description="list the DNS records in the zone"
s_usage=\
"
$breadcrumbs                   ; list the records
$breadcrumbs --zone=<name>     ; list the records in this zone
$breadcrumbs --json            ; the records as JSON
"

$METADATAONLY && return

# shellcheck source=../lib/cloudflare.sh
source "${my_dir}/../lib/cloudflare.sh"

zone=""
as_json=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --zone=*) zone="${1#--zone=}" ;;
        --json) as_json="--json" ;;
        --confirm|-Y) ;;
        --dry-run|-N) ;;
        --help|-H|-?) ;;
        -*) ;;
    esac
    shift
done

args=(dns-list)
[[ -n "$zone" ]] && args+=("--zone=${zone}")
[[ -n "$as_json" ]] && args+=("$as_json")

cloudflare_run "${args[@]}"
