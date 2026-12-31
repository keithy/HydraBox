# publication/direct/_functions.sh — the plain option.
#
# The box's own address. No tunnel, no mesh, no name: ssh goes
# straight there, and there is nothing to publish.
#
# This is the default, and it is the reason the others are optional.
# A box with no publication option is a box on an address.

# publication_proxy_command <hostname>
#
# Nothing. The address is the address.
publication_proxy_command ()
{
    return 0
}

# publication_publish <hostname>
#
# Nothing. There is no name to publish.
publication_publish ()
{
    return 0
}
