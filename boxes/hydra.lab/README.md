# hydra.lab — the box.
#
# The box's model is box.pkl, and its tree is ROOT/: everything in
# there is copied to the root of the installed system, so the paths
# in it are the paths on the box.
#
#   ROOT/etc/nixos/         the host's configuration, at /etc/nixos
#   ROOT/etc/cloudflared/    the tunnel's credentials, at /etc/cloudflared
#
# It is the estate's shape: a box's configuration lives at /etc/nixos
# on the host, and the tree that carries it is synced back.
#
# ## How the tree gets there
#
# The conversion cooks the tree and copies it to the box in one
# tarball. nixos-anywhere reads the flake from the unpacked tree, and
# its --extra-files tars the tree's contents into the mounted target
# filesystem — after disko has written the disk, so the files survive
# the install.
#
# ## Secrets
#
# A secret in a flake is a secret in the nix store, and the store is
# what the snapshot keeps. So a secret does not go in the flake — it
# goes in the tree as a template, and the cook step renders it from
# the environment.
#
# The templates are removed once they are rendered, and so is the
# box's json, so none of them lands on the system.
#
# The rendering is the estate's own: bash-tpl, in place, from the
# environment. The token comes from the estate's secrets file, and the
# account, the tunnel's id and its hostname from the local mise
# configuration.
