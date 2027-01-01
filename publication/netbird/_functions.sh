# publication/netbird/_functions.sh — the NetBird mesh.
#
# The box runs netbird, which joins a WireGuard mesh and holds a
# WireGuard interface. The peers on that mesh reach the box through
# it, so the box needs no port open to the world and no name
# published on it.
#
# A mesh needs neither of the two things this interface asks for.
#
# The ssh: a mesh resolves the name itself, so the client needs no
# ProxyCommand — it reaches the peer directly, over the mesh.
#
# The name: a mesh's name is the mesh's own registration. There is
# nothing to publish, because the peers are already told, and the
# name is theirs.
#
# So this option is two functions that do nothing, and the reason
# they do nothing is the whole of what a mesh is. The `direct` option
# is the same, for the same reason, and this one says which.
#
# The NetBird *client* — the peers, the setup keys, the addresses —
# is in netbird-tool, and the connector that runs on the box is the
# box's own layer, modules/netbird.nix.

# publication_proxy_command <hostname>
#
# Nothing. The mesh resolves the name.
publication_proxy_command ()
{
    return 0
}

# publication_publish <hostname>
#
# Nothing. The mesh already knows the name.
publication_publish ()
{
    return 0
}
