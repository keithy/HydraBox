# cloudflare-tool lib
#
# The shared bits of the cloudflare commands.

# Where the client is.
#
# The binary is looked for in the tool's own bin directory first, and
# then on the PATH. The tool's setup builds it and links it into
# ~/.local/bin, so an installed copy is found without the tool having
# to know where it was installed.
#
# The path is worked out here rather than taken from the environment,
# because the conf file that sets CLOUDFLARE_TOOL is read by the
# dispatcher, and a sub-command does not inherit what it set.
function cloudflare_tool ()
{
    local candidate

    if [[ -n "${CLOUDFLARE_TOOL:-}" ]] && [[ -x "${CLOUDFLARE_TOOL}" ]]; then
        printf '%s' "${CLOUDFLARE_TOOL}"
        return 0
    fi

    # The tool's own bin directory, relative to this library.
    candidate="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/bin/cloudflare_tool"
    if [[ -x "$candidate" ]]; then
        printf '%s' "$candidate"
        return 0
    fi

    if command -v cloudflare_tool &>/dev/null; then
        command -v cloudflare_tool
        return 0
    fi

    return 1
}

# Run the client, with the arguments given.
#
# The credential comes from the environment, which mise sets from the
# estate's secrets file. It is never read from a file here.
function cloudflare_run ()
{
    local tool
    tool="$(cloudflare_tool)" || {
        echo "error: the cloudflare client is not built" >&2
        echo "  run 'hb cloudflare setup' to build it" >&2
        return 1
    }

    "$tool" "$@"
}
