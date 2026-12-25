# ROOT — the box's tree that becomes the system's root.
#
# The files here are copied to the root of the installed system, so
# their paths are absolute: `etc/cloudflared/hydra.json` lands at
# `/etc/cloudflared/hydra.json`.
#
# The tree rides inside the flake's tarball, under ROOT/, so it is one
# crossing to the box. The conversion then passes it to nixos-anywhere
# as `--extra-files`, which tars its contents into the mounted target
# filesystem — after disko has written the disk, so it survives the
# install.
#
# ## What belongs here
#
# The files Nix does not manage, and that the system needs:
#
#   etc/cloudflared/hydra.json    the tunnel's credentials
#
# ## What does not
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
