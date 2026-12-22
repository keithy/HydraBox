# Dispatcher alias: `prep` -> ./prep-tool
#

me "$BASH_SOURCE" #tradition

s_description="prep tool (build environment)"

g_subTool "${my_dir}/../prep-tool" prep

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
