#!/usr/bin/env bash
# `hb cloudflare reverse-proxy` — put a name in front of the box.
#
# The client is a Nim binary, and it does the work. This file is the
# command's shell: it takes the metadata the dispatcher fetched from
# the binary, and runs the binary.
#
# The description and the usage are not written here. They come from
# the binary, next to the code that implements the command, so there
# is one copy of them and it cannot drift.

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

if $METADATAONLY; then
    # The usage block is assembled here rather than in the binary,
    # because the binary cannot know the framework's breadcrumbs.
    s_usage="
$breadcrumbs                    ; the command
$(printf '%s' "$s_usage" | sed "s|^|$breadcrumbs |")
"
    return
fi

if [[ -z "${CLOUDFLARE_TOOL}" ]]; then
    echo "error: the cloudflare client is not built" >&2
    echo "  run 'hb cloudflare setup' to build it" >&2
    exit 1
fi

exec "${CLOUDFLARE_TOOL}" reverse-proxy "$@"
