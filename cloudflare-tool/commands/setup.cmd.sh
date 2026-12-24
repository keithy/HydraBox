#!/usr/bin/env bash
# `hb cloudflare setup` — build the client.
#
# The client is a Nim binary, and it has to be built before it can be
# used. This builds it and links it into ~/.local/bin, so that the
# commands find it wherever hb is run from.
#
# The build needs a Nim toolchain, and it needs SSL: without it,
# std/httpclient refuses to connect over TLS, and the whole client is
# TLS. The define is in the source, so it does not matter how the
# binary is compiled.

me "$BASH_SOURCE" #tradition

s_description="build the cloudflare client"
s_usage=\
"
$breadcrumbs              ; build the client
$breadcrumbs --clean      ; remove the build output
"

$METADATAONLY && return

# shellcheck source=../lib/cloudflare.sh
source "${my_dir}/../lib/cloudflare.sh"

tool_dir="$(cd "${my_dir}/.." && pwd)"

if ! command -v nim &>/dev/null && ! command -v nimble &>/dev/null; then
    echo "error: nim is not on the PATH" >&2
    echo "  the toolchain is in mise: add 'nim = \"latest\"' to the tool's mise config" >&2
    exit 1
fi

if [[ "${1:-}" == "--clean" ]]; then
    rm -rf "${tool_dir}/build" "${tool_dir}/buildtests"
    rm -f "${tool_dir}/bin/cloudflare_tool"
    echo "cleaned: the build output is gone"
    exit 0
fi

echo
echo "setup:   building the client"

cd "$tool_dir" || exit 1

if command -v nimble &>/dev/null; then
    nimble build || {
        echo "error: the client did not build" >&2
        exit 1
    }
else
    nim c -d:ssl -d:release --nimcache:build -o:bin/cloudflare_tool src/cli.nim || {
        echo "error: the client did not build" >&2
        exit 1
    }
fi

if [[ ! -x "${tool_dir}/bin/cloudflare_tool" ]]; then
    echo "error: the client was not built" >&2
    exit 1
fi

# Link it into the PATH, so that an installed copy is found.
link_dir="${HOME}/.local/bin"
if mkdir -p "$link_dir" 2>/dev/null; then
    ln -sf "${tool_dir}/bin/cloudflare_tool" "${link_dir}/cloudflare_tool"
    echo
    echo "setup:   linked into ${link_dir}/cloudflare_tool"
fi

echo
echo "setup:   the client is built."
echo "         'hb cloudflare dns-list' will read the zone."
