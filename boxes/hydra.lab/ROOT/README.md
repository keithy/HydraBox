# ROOT — the box's tree, which becomes the system's root.
#
# Everything here is copied to the root of the installed system, so the
# paths are the paths on the box:
#
#   etc/nixos/         the host's configuration, at /etc/nixos
#   etc/cloudflared/    the tunnel's credentials, at /etc/cloudflared
#
# It is the estate's shape: a box's configuration lives at /etc/nixos
# on the host, and the tree that carries it is synced back.
#
# ## How it gets there
#
# The conversion cooks the tree and copies it to the box in one
# tarball. nixos-anywhere reads the flake from the unpacked tree, and
# its --extra-files tars the tree's contents into the mounted target
# filesystem — after disko has written the disk, so the files survive
# the install.
#
# ## What does not belong here
#
# A secret in a flake is a secret in the nix store, and the store is
# what the snapshot keeps. So a secret does not go in the flake — it
# goes here, as a template, and the cook step renders it from the
# environment.
#
# The templates are removed once they are rendered, and the box's json
# and this README are removed too, so none of them lands on the
# system.
#
# The rendering is the estate's own: bash-tpl, in place, from the
# environment. The token comes from the estate's secrets file, and the
# account, the tunnel's id and its hostname from the local mise
# configuration.
