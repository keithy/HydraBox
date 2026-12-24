# Dispatcher alias: `cloudflare` -> ./cloudflare-tool
#
# The same pattern `remote` and `bashaform` use. The cloudflare
# sub-suite owns the DNS and the proxy; the commands inside it are the
# verbs.

me "$BASH_SOURCE" #tradition

s_description="cloudflare (the DNS and the proxy)"

g_subTool "${my_dir}/../cloudflare-tool" cloudflare

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
