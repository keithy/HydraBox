#!/usr/bin/env bash
# setup.cmd.sh — build the cloudflare client.
#
# The client is a Nim binary, and it has to be built before it can be
# used. This builds it and links it beside each command's shim, under
# the command's own name — because that is what the framework looks
# for: a .cmd.conf file looks for a file of the same name beside it.
#
# The build needs a Nim toolchain, and it needs SSL: without it,
# std/httpclient refuses to connect over TLS, and the whole client is
# TLS. The define is in the source, so it does not matter how the
# binary is compiled.
#
# This is a .cmd.sh rather than a .cmd.conf, because it is a shell
# script — and it does the work itself rather than handing over to the
# binary, because the binary is what it is building.

me "$BASH_SOURCE"

s_description="build the cloudflare client"
s_usage=\
"
$breadcrumbs              ; build the client
$breadcrumbs --clean      ; remove the build output
"

$METADATAONLY && return

tool_dir="$(cd "${my_dir}/.." && pwd)"
commands_dir="${tool_dir}/commands"
if [[ "${1:-}" == "--clean" ]]; then
    rm -rf "${tool_dir}/build" "${tool_dir}/buildtests"
    rm -f "${tool_dir}"/bin/dns_list "${tool_dir}"/bin/dns_set \
          "${tool_dir}"/bin/reverse_proxy "${tool_dir}"/bin/tunnel \
          "${tool_dir}/bin/cloudflare-test"
    for shim in "${commands_dir}"/*.cmd.conf; do
        [[ -f "$shim" ]] || continue
        name="$(basename "${shim}" .cmd.conf)"
        rm -f "${commands_dir}/${name}"
    done
    echo "cleaned: the build output is gone"
    exit 0
fi

if ! command -v nim &>/dev/null && ! command -v nimble &>/dev/null; then
    echo "error: nim is not on the PATH" >&2
    echo "  the toolchain is in mise: add nim to the tool's mise config" >&2
    exit 1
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
    # Without nimble, each command is compiled on its own. The names
    # are underscored, because a Nim module name cannot carry a
    # hyphen.
    for module in dns_list dns_set reverse_proxy tunnel; do
        nim c -d:ssl -d:release --nimcache:build \
            -o:"${tool_dir}/bin/${module}" "src/${module}.nim" || {
            echo "error: the client did not build" >&2
            exit 1
        }
    done
fi

echo
echo "setup:   linking it beside the commands"

# One link per command, under the command's own name. The framework
# finds a .cmd.conf's sibling by that name.
#
# The binary is named with an underscore, because a Nim module name
# cannot carry a hyphen. The link is named with the hyphen, because
# that is the name the framework looks for.
linked=0
for shim in "${commands_dir}"/*.cmd.conf; do
    [[ -f "$shim" ]] || continue
    name="$(basename "${shim}" .cmd.conf)"
    built="${tool_dir}/bin/${name//-/_}"

    if [[ ! -x "$built" ]]; then
        echo "error: the client for ${name} was not built" >&2
        exit 1
    fi

    ln -sf "$built" "${commands_dir}/${name}"
    echo "          ${commands_dir}/${name}"
    linked=$((linked + 1))
done

if [[ "$linked" -eq 0 ]]; then
    echo "error: no command shims found in ${commands_dir}" >&2
    exit 1
fi

echo
echo "setup:   the client is built, and ${linked} command(s) are linked to it."
echo "         'hb cloudflare dns-list' will read the zone."
