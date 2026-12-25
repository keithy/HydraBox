# The tunnel layer.
#
# This is how the host is reached from outside. `cloudflared` runs on
# the box and makes an outbound connection to Cloudflare; Cloudflare
# then reaches the box through that tunnel, and the box never needs a
# public address at all.
#
# It is the third layer: the box underneath, the Hydra services on
# top, and this between them and the world.
#
# It is opt-in. The flake offers two outputs — `hydra` and
# `hydra-tunnel` — and the box says which one it is, in its meta:
#
#     meta.nixosOutput = "hydra-tunnel"
#
# ## The credentials
#
# A tunnel needs a credentials file, and a secret in a flake is a
# secret in the nix store — where anyone with the store can read it,
# and the store is what the snapshot keeps.
#
# So the credentials are not here. They are rendered by the cook step
# from the environment, into the box's tree, and this configuration
# points at the rendered file — at /etc/cloudflared/hydra.json on the
# box.
#
# The cook step is the estate's own: it renders every "*-tmpl.*" file
# in place, with bash-tpl, from the environment. The template is in
# the tree at /etc/cloudflared, and it is cooked with the token from
# the estate's secrets file. The conversion cooks the tree before it
# copies it, so the rendered file is what reaches the box.

{ config, pkgs, lib, ... }:

let
  # The hostname the tunnel answers on. It is this machine's, and it
  # is cooked in from the environment — the local mise configuration.
  hostname = "<% ${CLOUDFLARE__TUNNEL_HOSTNAME:-} %>";
in
{
  # --- the tunnel -------------------------------------------------------

  services.cloudflared.tunnels."<% ${CLOUDFLARE__TUNNEL_NAME:-hydra} %>" = {
    # The credentials, cooked.
    #
    # The path is the one the box's tree puts them at, and the tree
    # is what becomes the system's root. So this is a path on the
    # installed system, not in the store — which is the point: a
    # secret in a flake is a secret in the store, and the store is
    # what the snapshot keeps.
    #
    # The module hands it to systemd as a LoadCredential, so the
    # service reads it from /run/credentials and nothing else can.
    credentialsFile = "/etc/cloudflared/hydra.json";

    # Where the traffic goes. The Hydra's web interface, on the
    # loopback — the tunnel is the only thing that can reach it, and
    # the box's own port is not open to the world.
    ingress.${hostname} = "http://127.0.0.1:3000";

    # And what happens when nothing matches. Nothing.
    default = "http_status:404";

    # The connection to Cloudflare. QUIC is the default and the
    # faster one, and it falls back to HTTP/2 on its own.
    protocol = "auto";
    edgeIPVersion = "auto";
  };
}
