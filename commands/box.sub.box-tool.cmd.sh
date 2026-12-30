# Dispatcher alias: `box` -> ./box-tool
#
# The box's lifecycle: rent, convert, update, park, release, resume.
# The commands are in the suite's own directory, and this is the way
# in to them.
#
#   hb box park          ; park the build host
#   hb box resume        ; a build host again, from its snapshot
#

me "$BASH_SOURCE" #tradition

s_description="box tool (the host's lifecycle)"

g_subTool "${my_dir}/../box-tool" box

$METADATAONLY && return

g_readConfig "$s_dest_path"

g_nextDispatch
