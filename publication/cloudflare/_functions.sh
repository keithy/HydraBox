# publication/cloudflare/_functions.sh — the Cloudflare tunnel.
#
# The box runs cloudflared, which dials out to Cloudflare's edge and
# holds the connection open. Cloudflare reaches the box back through
# it, so the box needs no port open to the world and no address of
# its own.
#
# The name is published as a CNAME at the tunnel's address, and a
# client reaches the box by asking the edge for it — which is what
# the ProxyCommand does.
#
# The Cloudflare *client* — the DNS, the tunnels, the secrets — is in
# cloudflare-tool, and this is the one thing of it that the ssh
# configuration needs.
#
# The tunnel's id is this machine's fact, not the box's: it is the
# account's tunnel, and it lives in the local mise configuration
# beside the account's credentials. The box's model says the name.

# publication_proxy_command <hostname>
#
# The line an ssh uses to go through the edge.
#
# cloudflared speaks the ssh protocol to the edge over https, and the
# edge carries it down the tunnel to the box's sshd. The hostname is
# the one the tunnel answers on.
publication_proxy_command ()
{
    local hostname="${1:-}"
    [[ -z "$hostname" ]] && return 0

    printf 'ProxyCommand cloudflared access ssh --hostname %s\n' "$hostname"
}

# publication_publish <hostname>
#
# Point the name at the tunnel, so that the edge answers for it.
#
# A CNAME, and not an A record: the tunnel's address is a name of its
# own, and Cloudflare's edge is what resolves it. Proxied, because
# the edge is what carries the traffic — an unproxied record would
# resolve the tunnel's address directly, which is not a host that
# serves the name.
publication_publish ()
{
    local hostname="${1:-}"
    local tunnel_id="${HYDRA__CLOUDFLARE__TUNNEL_ID:-}"

    if [[ -z "$hostname" ]]; then
        echo "error: no hostname to publish" >&2
        return 1
    fi

    if [[ -z "$tunnel_id" ]]; then
        echo "error: HYDRA__CLOUDFLARE__TUNNEL_ID is not set — the tunnel's id is the account's, and it lives in the local mise configuration" >&2
        return 1
    fi

    "${g_path:-hb}" cloudflare dns-set \
        --name="$hostname" \
        --content="${tunnel_id}.cfargotunnel.com" \
        --type=CNAME \
        --proxied \
        "$@"
}
