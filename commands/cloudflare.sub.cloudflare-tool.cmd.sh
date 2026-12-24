# Dispatcher alias: `cloudflare` -> ./cloudflare-tool
#
# The cloudflare sub-suite is a Nim binary. This dispatcher is the
# only shell in it that the framework reaches directly; the commands in
# the suite are .cmd.conf shims that carry their metadata and run the
# binary.
#
# It does two things, and which one it does depends on the framework's
# METADATAONLY flag:
#
#   metadata   the framework is collecting the suite's metadata — for
#              the command list, or for the help. There is nothing to
#              do here: each command's own .cmd.conf carries its
#              description and usage, and the framework sources those.
#
#   run        the framework is running a command. The dispatch hands
#              over to the suite, and the command's own .cmd.conf
#              marshals its options into the environment and runs the
#              binary.
#
# The binary does one thing per command and nothing else. It knows
# nothing about descriptions, usage or listings — those belong to the
# shims, which the framework reads.

me "$BASH_SOURCE" #tradition

s_description="cloudflare (the DNS and the proxy)"

g_subTool "${my_dir}/../cloudflare-tool" cloudflare

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
