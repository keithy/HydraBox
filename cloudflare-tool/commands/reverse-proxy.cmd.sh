#!/usr/bin/env bash
# `hb cloudflare reverse-proxy` — put a name in front of the box.
#
# The client is a Nim binary, and it does the work. This file is the
# command's shell: it takes the metadata from the binary — which
# knows its own description and usage, and reads the framework's
# breadcrumbs from the environment — and runs the binary.
#
# There is no logic here but the metadata and the exec.

me "$BASH_SOURCE" #tradition

# The client.
CLOUDFLARE_TOOL="${CLOUDFLARE_TOOL:-${my_dir}/../bin/cloudflare_tool}"
if [[ ! -x "${CLOUDFLARE_TOOL}" ]]; then
    CLOUDFLARE_TOOL="$(command -v cloudflare_tool 2>/dev/null || true)"
fi

# The metadata: the binary's own description and usage for this
# command. The dispatcher fetched the whole suite's, and left them in
# the framework's shell; this is the fallback for when it did not.
if [[ -z "${s_description_reverse_proxy:-}" ]] && [[ -n "${CLOUDFLARE_TOOL}" ]]; then
    eval "$("${CLOUDFLARE_TOOL}" metadata reverse-proxy 2>/dev/null)"
fi

s_description="${s_description_reverse_proxy:-put a name in front of the box.}"
s_usage="${s_usage_reverse_proxy:-}"

$METADATAONLY && return

if [[ -z "${CLOUDFLARE_TOOL}" ]]; then
    echo "error: the cloudflare client is not built" >&2
    echo "  run 'hb cloudflare setup' to build it" >&2
    exit 1
fi

exec "${CLOUDFLARE_TOOL}" reverse-proxy "$@"
