# remote _default — what this sub-suite can do.
#
# With no verb, this lists the verbs. It does not run one: a default
# action is a fallback, not an answer to a question nobody asked.

me "$BASH_SOURCE" #tradition

command="_default"
s_description="the build host: sync, exec, test"
s_usage=\
"
$breadcrumbs              ; list the verbs
$breadcrumbs sync         ; the two-way mutagen session
$breadcrumbs exec         ; run a command on the host
$breadcrumbs test         ; check the host answers
"

$METADATAONLY && return

$GDEBUG && echo "Command: '$command'"

target="${REMOTE_TARGET:-}"

if [[ -n "$target" ]]; then
    echo "host:   ${target%:*}"
    echo "remote: ${target#*:}"
    echo
fi

cat <<'EOF'
verbs:
  sync    the two-way mutagen session — the source goes out, the artefact comes home
  exec    run a command on the build host
  test    check the build host answers ssh
EOF

exit 0
