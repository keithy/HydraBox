#!/usr/bin/env bash
# The setup key command.
#
# A setup key is the mesh's credential for one box: a secret that says
# "this machine may join, once". NetBird's client reads it at login,
# and the login is a one-time thing -- the peer is registered and the
# key is spent.
#
# The key cannot be read back. The NetBird API masks it in the list of
# setup keys, so the only place the full key ever exists is the reply
# to the request that creates it. That is why this command creates one
# and stores it, rather than listing and picking one.

me "$BASH_SOURCE"

s_description="create a NetBird setup key, for a box to join the mesh with"

s_usage=\
"
$breadcrumbs                    ; create a setup key and store it
$breadcrumbs --name=<name>      ; name the key after the box
$breadcrumbs --store            ; store a key made by hand, read from stdin
$breadcrumbs --show             ; show what would be done
"

$METADATAONLY && return

# Where the NetBird Cloud API lives, and how it is reached.
netbird_api="https://api.netbird.io"

# The secret that names the key in the estate's secrets file. It is
# the name the tree's template renders, so the cook step finds it.
setup_key_name="HYDRA_LAB__NETBIRD__SETUP_KEY"

# The secrets file, and the agent that decrypts it.
secrets_file="${ANGELBOX_SECRETS:-${HOME}/realm/home.lab/secrets}/angelbox.sops.json"

name=""
show_only=false
store=false
while [[ $# -gt 0 ]]; do
    case "$1" in
        --name=*) name="${1#--name=}" ;;
        --store)  store=true ;;
        --show)   show_only=true ;;
        --*)      : ;;
        -*)       : ;;
    esac
    shift
done

# The API key. The estate names it for the realm it serves, so both
# spellings are accepted. It is only wanted when the key is created on
# the account; a key made by hand needs nothing from NetBird.
api_key="${HYDRA__NETBIRD__API_KEY:-${HYDRA_LAB__NETBIRD__API_KEY:-}}"

if [[ -z "$name" ]]; then
    name="hydra-$(date +%Y%m%d)"
fi

if $store; then
    # A key made by hand. NetBird shows it once, at creation, and
    # masks it in the list afterwards -- so it is read from here, and
    # it is read from stdin so that it never lands in the shell
    # history.
    if $show_only || ! $CONFIRM; then
        echo "would store the setup key read from stdin"
        echo "  in the estate's secrets as ${setup_key_name}"
        echo "  in ${secrets_file}"
        $CONFIRM || echo "dryrun: --confirm required to proceed"
        exit 0
    fi
    read -r -s key || true
    echo
    if [[ -z "$key" ]]; then
        echo "error: no key on stdin" >&2
        exit 1
    fi
else
    if $show_only || ! $CONFIRM; then
        echo "would create a NetBird setup key named '${name}' on ${netbird_api}"
        echo "would store it in the estate's secrets as ${setup_key_name}"
        echo "  in ${secrets_file}"
        echo "  (a setup key may be used once -- the box spends it when it joins)"
        $CONFIRM || echo "dryrun: --confirm required to proceed"
        exit 0
    fi
fi

if ! $store; then
    if [[ -z "$api_key" ]]; then
        echo "error: no NetBird API key -- HYDRA__NETBIRD__API_KEY is the estate's secret for it" >&2
        exit 1
    fi
    # The key itself. The reply is the only place it is ever whole.
    created="$(curl -sS -X POST "${netbird_api}/api/setup-keys" \
        -H "Authorization: Token ${api_key}" \
        -H "Content-Type: application/json" \
        -d "{\"name\":\"${name}\",\"type\":\"one-off\",\"usage_limit\":1,\"ephemeral\":false}")"

    key="$(printf '%s' "$created" | jq -r '.key // empty')"
    key_id="$(printf '%s' "$created" | jq -r '.id // empty')"

    if [[ -z "$key" ]]; then
        echo "error: the NetBird API did not return a key" >&2
        printf '%s\n' "$created" | jq -r '.message // .' >&2 2>/dev/null || printf '%s\n' "$created" >&2
        exit 1
    fi
fi

# The secret is stored, encrypted, beside the estate's other secrets.
# The recipient is the file's own, so the key stays where it can be
# read by whoever can already read the file.
recipient="$(jq -r '.sops.age[0].recipient' "$secrets_file" 2>/dev/null)"
if [[ -z "$recipient" || "$recipient" == "null" ]]; then
    echo "error: no age recipient in ${secrets_file}" >&2
    exit 1
fi

tmp="$(mktemp)"
plain="$(mktemp)"
trap 'rm -f "$tmp" "$plain"' EXIT

# sops reads the file it is given, and writes to stdout. The plaintext
# goes through a file for the same reason: the key must not be on a
# command line, where it would be in the process list and the history.
sops --decrypt "$secrets_file" \
    | jq --arg k "$setup_key_name" --arg v "$key" 'del(.sops) + {($k): $v}' > "$plain"

sops --encrypt --age "$recipient" --input-type json --output-type json "$plain" > "$tmp"

mv "$tmp" "$secrets_file"
trap - EXIT

if $store; then
    echo "setup key stored: ${setup_key_name} in ${secrets_file}"
else
    echo "setup key created: ${key_id}"
    echo "  named:  ${name}"
    echo "  stored: ${setup_key_name} in ${secrets_file}"
    echo "  it may be used once -- the box spends it when it joins"
fi
