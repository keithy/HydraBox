me "$BASH_SOURCE" #tradition
s_description="create the Hydra administrator on a build host"
s_usage=\
"
$breadcrumbs                  ; the administrator, as the environment names it
$breadcrumbs --name=<name>    ; the user's name
$breadcrumbs --password=<pw>  ; the user's password
$breadcrumbs --host=<name>    ; the build host
$breadcrumbs --roles=<a,b>    ; the roles; admin by default
"
$METADATAONLY && return
if ! command -v jq &>/dev/null; then
    echo "error: jq not found on PATH" >&2
    exit 1
fi
source "${HYDRABOX_LIB:-${g_dir}/remote-tool/lib}/host.sh"
boxes_dir="${HYDRABOX_BOXES:-${g_dir}/hydrabox-examples}"
boxes_dir="${boxes_dir/#\~/$HOME}"
project="${HB_PROJECT:-$PWD}"
project="${project/#\~/$HOME}"
default_host="${HB_HOST:-hydra.hcloud}"

# The name and the password come from the environment by default — the
# secrets file, which mise reads. The environment's names are the
# estate's scheme: APP__FIELD.
name="${HYDRA__CLOUDFLARE__ADMIN_USER:-}"
password="${HYDRA__CLOUDFLARE__ADMIN_PASSWORD:-}"
roles="admin"
host="$default_host"

while [[ $# -gt 0 ]]; do
    case "$1" in
        --name=*) name="${1#--name=}" ;;
        --password=*) password="${1#--password=}" ;;
        --roles=*) roles="${1#--roles=}" ;;
        --host=*) host="${1#--host=}" ;;
        --confirm|--dry-run|--help|-H) ;;
        -*) echo "error: unknown option: $1" >&2; exit 2 ;;
        *)  echo "error: unexpected argument: $1" >&2; exit 2 ;;
    esac
    shift
done

if [[ -z "$name" ]]; then
    echo "error: no name for the user" >&2
    echo "  --name=<name>, or HYDRA__CLOUDFLARE__ADMIN_USER in the environment" >&2
    exit 1
fi
if [[ -z "$password" ]]; then
    echo "error: no password for the user" >&2
    echo "  --password=<password>, or HYDRA__CLOUDFLARE__ADMIN_PASSWORD in the environment" >&2
    exit 1
fi

# The name and the roles go into a shell command on the box, so they
# are checked here rather than trusted.
#
# They are not quoted there either — the command is inside single
# quotes already, and a second layer of quoting is where quoting goes
# wrong. So they are restricted to characters the shell cannot eat.
if [[ ! "$name" =~ ^[A-Za-z0-9._-]+$ ]]; then
    echo "error: the name has characters the shell would eat: $name" >&2
    echo "  letters, digits, dot, dash and underscore only" >&2
    exit 1
fi
role_args=""
for role in ${roles//,/ }; do
    [[ -z "$role" ]] && continue
    if [[ ! "$role" =~ ^[a-z][a-z-]*$ ]]; then
        echo "error: a role has characters the shell would eat: $role" >&2
        echo "  lower case letters and dashes only" >&2
        exit 1
    fi
    role_args+=" --role ${role}"
done

box_dir="${boxes_dir}/${host}"
[[ "$box_dir" != /* ]] && box_dir="$PWD/$box_dir"
if [[ ! -f "${box_dir}/.box.json" ]]; then
    echo "error: no build host named '$host'" >&2
    echo "  looked in $boxes_dir" >&2
    echo "  available: $(cd "$boxes_dir" && ls -d */ 2>/dev/null | tr -d '/' | tr '\n' ' ')" >&2
    exit 1
fi

echo "host:    $host"
echo "user:    $name"
echo "roles:   ${roles}"
echo

# The password is hashed here, and only the hash goes to the box.
#
# Hydra stores an Argon2id hash, and hydra-create-user takes one with
# --password-hash — so the plaintext never has to leave this machine.
# The password goes into the hashing on its standard input, so it is
# not in the hashing's arguments either.
#
# The parameters are Hydra's own: Argon2id, 256MB, three passes, one
# lane, and a sixteen byte salt and hash.
hash="$(printf '%s' "$password" | uv run --with argon2-cffi --no-project -- python -c '
import argon2, secrets, sys

hasher = argon2.PasswordHasher(
    time_cost=3,
    memory_cost=262144,
    parallelism=1,
    hash_len=16,
    salt_len=16,
)
sys.stdout.write(hasher.hash(sys.stdin.read(), salt=secrets.token_bytes(16)))
' 2>/tmp/hydrabox-hash.err)" || {
    echo "error: could not hash the password" >&2
    sed 's/^/  /' /tmp/hydrabox-hash.err >&2 2>/dev/null
    rm -f /tmp/hydrabox-hash.err
    exit 1
}
rm -f /tmp/hydrabox-hash.err

if [[ ! "$hash" == \$argon2id\$* ]]; then
    echo "error: the hashing did not produce an argon2id hash" >&2
    exit 1
fi

# The hash travels as base64.
#
# The hash is a PHC string: $argon2id$v=19$m=262144,t=3,p=1$salt$hash — and
# the dollars are what a shell eats. So it is encoded, and the encoded
# form has no characters a shell would touch.
hash_b64="$(printf '%s' "$hash" | base64 | tr -d '\n')"

# And the command runs as the hydra user, because the database is
# reached over a unix socket with peer authentication: the connecting
# user must be hydra.
#
# The base64 is decoded inside that command, so the hash is expanded by
# one shell only. Decoded out here and put in the command, it would be
# expanded twice — once by the box's shell and once by the hydra
# user's — and the dollars would be eaten both times.
conf="$(hydrabox_host_write_config "${box_dir}/.box.json" "$project")" || {
    echo "error: could not write the host configuration" >&2
    exit 1
}

remote_cmd="su -s /bin/sh hydra -c 'hash=\$(printf %s \"${hash_b64}\" | base64 -d); hydra-create-user ${name} --password-hash \"\$hash\"${role_args}'"

echo "── creating the user ───────────────────────────────────"
if ! "$g_path" remote exec -- "$remote_cmd"; then
    echo
    echo "error: could not create the user on $host" >&2
    exit 1
fi

echo
echo "created: ${name} on ${host}"
echo "  the roles are in the userroles table, and Hydra checks them"
echo "  by their bare names — admin, eval-jobset, create-projects,"
echo "  cancel-build, bump-to-front, restart-jobs."
