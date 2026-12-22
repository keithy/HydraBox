# Dispatcher alias: `remote` -> ./remote-tool
#

me "$BASH_SOURCE" #tradition

s_description="remote tool (the build host)"

g_subTool "${my_dir}/../remote-tool" remote

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
