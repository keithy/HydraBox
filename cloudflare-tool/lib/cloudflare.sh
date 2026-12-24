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

# The command's metadata, from the client.
#
# The client knows its own description and usage: they are next to the
# code that implements the command, so they cannot drift away from it.
#
# What it prints is a set of shell assignments — s_description and
# s_usage — and the framework's shell evaluates them. That is the
# whole of the contract between the two: the shell asks, the binary
# answers.
#
# The usage block is assembled here rather than in the binary, because
# the binary cannot know the framework's breadcrumbs — the trail of
# command names the framework keeps as it descends the tree. The
# client supplies the options; the shell supplies the crumbs.
function cloudflare_metadata ()
{
    local command="$1"
    local tool
    local meta

    tool="$(cloudflare_tool)" || return 1

    meta="$("$tool" metadata "$command" 2>/dev/null)" || return 1
    [[ -z "$meta" ]] && return 1

    eval "$meta"

    # The usage block, with the breadcrumbs in it.
    s_usage="
$breadcrumbs                    ; the command
$(printf '%s' "$s_usage" | sed "s|^|$breadcrumbs |")
"

    return 0
}
