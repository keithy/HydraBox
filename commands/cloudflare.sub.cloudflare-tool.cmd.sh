# Dispatcher alias: `cloudflare` -> ./cloudflare-tool
#
# The cloudflare sub-suite is a Nim binary. This dispatcher is the
# only shell in it that the framework reaches directly; the commands in
# the suite are thin stubs that run the binary.
#
# It does two things, and which one it does depends on the framework's
# METADATAONLY flag:
#
#   metadata   the framework is collecting the suite's metadata — for
#              the command list, or for the help. The binary is asked
#              for it, and what it prints is evaluated into the
#              framework's variables. The commands in the suite then
#              take their description from those variables.
#
#   run        the framework is running a command. The dispatch hands
#              over to the suite, and the command's own stub runs the
#              binary.
#
# Why the binary supplies the metadata: it knows its own description
# and usage, because they are next to the code that implements them.
# There is one copy of them, and it cannot drift.
#
# Why the metadata has to be shell assignments: the framework's
# contract is bash. A command is *sourced* into the framework's own
# process, and it talks back by setting variables — s_description,
# s_usage, s_opts. A Nim binary cannot be sourced, so it cannot set
# a variable in the framework's shell by itself. What it can do is
# print shell assignments, and the framework's shell can evaluate
# them. That is the whole of the contract between the two.

me "$BASH_SOURCE" #tradition

s_description="cloudflare (the DNS and the proxy)"

g_subTool "${my_dir}/../cloudflare-tool" cloudflare

if $METADATAONLY; then
    # The framework is collecting the metadata. The binary is asked for
    # it, and what it prints is evaluated into the framework's
    # variables.
    #
    # The suite's commands each have a description and a usage, and
    # the binary prints them all as one set of assignments — with the
    # command's name in the variable's name. The commands in the suite
    # read them from there, when the framework sources them.
    #
    # The variables are in the framework's own shell, because the
    # command files are sourced into it too. That is why they are
    # visible: the framework's contract is sourcing, and everything
    # sourced shares one scope.
    CLOUDFLARE_TOOL="${CLOUDFLARE_TOOL:-${my_dir}/../cloudflare-tool/bin/cloudflare_tool}"
    if [[ ! -x "${CLOUDFLARE_TOOL}" ]]; then
        CLOUDFLARE_TOOL="$(command -v cloudflare_tool 2>/dev/null || true)"
    fi

    if [[ -n "${CLOUDFLARE_TOOL}" ]]; then
        eval "$("${CLOUDFLARE_TOOL}" metadata 2>/dev/null)"
    fi

    return
fi

g_readConfig "$s_dest_path"

g_nextDispatch
