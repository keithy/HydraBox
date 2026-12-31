# Dispatcher alias: `netbird` -> ./netbird-tool
#

me "$BASH_SOURCE" #tradition

s_description="netbird (the VPN)"

g_subTool "${my_dir}/../netbird-tool" netbird

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
