# publication/_functions.sh — how a box is published.
#
# A box is published under a name, and something carries the traffic
# to it. The plain way is the box's own address. Other ways exist, and
# the box's model says which one it uses:
#
#   meta.publication = "cloudflare"
#
# The options are the ones the feature list names — a Cloudflare
# tunnel, an nginx reverse-proxy, a NetBird network, a Tailscale
# network — and each is a plugin: it knows about its own service and
# nothing else.
#
# An option answers two questions:
#
#   publication_proxy_command <hostname>
#       The ProxyCommand an ssh uses to reach <hostname> through this
#       option — or nothing, if the client needs none. A mesh network
#       resolves the name itself and needs none.
#
#   publication_publish <hostname>
#       Make <hostname> resolve to this option, so that a client
#       somewhere can find it. A tunnel's name is a DNS record; a
#       mesh's name is the mesh's own registration and there is
#       nothing to do.
#
# The naming is the estate's: bashaform chooses a provider the same
# way, and the two are the same idea — a named implementation of a
# capability, and the model says which.
#
# What is NOT here is the box's own half. The connector that serves
# the traffic — cloudflared, nginx, the mesh client — runs on the
# box, and its configuration is the box's tree. This is the other
# half: the name, and the way in from outside.

# publication_source <name>
#
# Usage:
#   publication_source "cloudflare"
#
# Source the named publication option's functions.
#
# The name comes from the box's model. A box that names no option
# gets the plain one, which is the address and nothing else.
publication_source ()
{
    local name="${1:-direct}"
    local dir="${HYDRABOX_PUBLICATIONS:-${g_dir:-.}/publication}/${name}"

    if [[ ! -f "${dir}/_functions.sh" ]]; then
        echo "error: no such publication option: ${name} (looked in ${dir})" >&2
        return 1
    fi

    # shellcheck source=/dev/null
    source "${dir}/_functions.sh"
}
