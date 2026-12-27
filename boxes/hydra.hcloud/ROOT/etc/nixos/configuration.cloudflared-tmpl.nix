# The cloudflared layer.
#
# This is how the host is reached from outside. `cloudflared` runs on
# the box and makes an outbound connection to Cloudflare; Cloudflare
# then reaches the box through that tunnel, and the box never needs a
# public address at all.
#
# It is the third layer: the box underneath, the Hydra services on
# top, and this between them and the world. And it is the layer of
# one service — cloudflared — so it is named for the service, not for
# the tunnel. The tunnel is the thing the service does; the service
# is what runs.
#
# It is opt-in. The flake offers three outputs — `hydra`,
# `hydra-k8s` and `hydra-cloudflared` — and the box says which one it
# is, in its meta:
#
#     meta.nixosOutput = "hydra-cloudflared"
#
# ## The credentials
#
# A tunnel needs a credentials file, and a secret in a flake is a
# secret in the nix store — where anyone with the store can read it,
# and the store is what the snapshot keeps.
#
# So the credentials are not here. They are rendered by the cook step
# from the environment, into the box's tree, at /etc/cloudflared on
# the box, and this configuration points the service at that file.
#
# The cook step is the estate's own: it renders every "*-tmpl.*" file
# in place, with bash-tpl, from the environment. The template is in
# the tree at /etc/cloudflared, and it is cooked with the token from
# the estate's secrets file. The conversion cooks the tree before it
# copies it, so the rendered file is what reaches the box.
#
# But the layer needs to know the tunnel's hostname, its id and its
# name — and it cannot read the credentials to find out, because
# reading them would put the secret in the nix store.
#
# So there are two files. The credentials, with the secret, which the
# service reads and Nix does not. And the details — the account, the
# id, the name, the hostname, and the secret's LENGTH — which this
# reads, and which Nix may copy into the store because there is
# nothing secret in it.
#
# The length is a number, and not a secret, and it is the whole of
# what the layer needs to know about the secret: Cloudflare's is
# forty-four characters, and anything else is refused.

{ config, pkgs, lib, ... }:

let
  # The tunnel's details, read from the file the cook rendered.
  #
  # The account, the tunnel's id, the tunnel's name and the hostname
  # it answers on. They are read from a file beside the credentials
  # — hydra-details.json, at /etc/cloudflared on the box.
  #
  # It is a separate file from the credentials because the credentials
  # hold the secret, and a secret that Nix reads is a secret in the
  # nix store — where anyone with the store can read it, and the
  # store is what the snapshot keeps. This file holds no secret, so
  # Nix may copy it into the store, which is harmless.
  #
  # So the secret is in exactly one file, and that file is not read
  # by Nix at all. The layer reads the details; the service reads the
  # credentials.
  #
  # The path is relative to this file, so it works wherever the tree
  # is: here on the machine that cooks it, or on the box.
  details = builtins.fromJSON (builtins.readFile ../cloudflared/hydra-details.json);

  hostname = details.Hostname;
  tunnelId = details.TunnelID;
  tunnelName = details.TunnelName;

  # Whether the tunnel's secret was given.
  #
  # The secret is NOT read here. It is a secret, and the file it is
  # in is not read by Nix, so what is known is its LENGTH — which is
  # a number, and not a secret.
  #
  # And the length is the whole of it: Cloudflare's secret is
  # forty-four characters, base64 of thirty-two random bytes, and
  # anything else is refused. So a length of forty-four says the
  # secret was set and is the right size.
  #
  # The length comes from the details file, which carries it.
  #
  # The details file holds the secret's length, and not the secret.
  # That is why it is a separate file and not just the credentials:
  # this one can be read by Nix, and the credentials cannot.
  secretLength = toString details.SecretLength;

  # The tunnel is configured, or it is not.
  #
  # Three things are needed: the hostname it answers on, the tunnel's
  # id, and its secret. Without the hostname there is no ingress
  # rule to match, and an empty key is not one. Without the id there
  # is no tunnel to connect to. And without the secret there is
  # nothing to authenticate with — which is checked by its length,
  # because the secret itself must not be in here.
  #
  # So the layer is off unless all three are there. The module is not
  # optional — it is enabled, and it makes a service for every tunnel
  # it is told about — so the tunnel is the thing that is optional,
  # and this is where it is opted out.
  #
  # The box names the output it wants, and the plain output has no
  # cloudflared in it at all. So this is only reached by a box that
  # asked for one. And a box that asked for one and was not given a
  # hostname, an id or a secret gets no service at all — rather than
  # a service that cannot work, failing every tenth of a second for
  # as long as the box is up.
  configured = hostname != "" && tunnelId != "" && secretLength == "44";
  enabled = configured;
in
{
  # The layer below.
  #
  # Each layer imports the one below it, so the chain is in the files
  # where a person reads it — and this layer is complete on its own.
  # The estate's layers are chained the same way.
  imports = [
    ./configuration.hydra.nix
  ];

  # --- the tunnel -------------------------------------------------------

  config = lib.mkIf enabled {
    # The module is not optional. It is enabled, and it makes a
    # service for every tunnel it is told about — so the tunnel is
    # the thing that is optional, and this is where it is opted out.
    #
    # Declaring a tunnel without enabling the module does nothing at
    # all: the module's services are under its own enable, so the
    # declaration would sit there and no service would be made.
    services.cloudflared.enable = true;

    services.cloudflared.tunnels.${tunnelName} = {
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

    # The service the module made for that tunnel, with two things
    # added.
    #
    # The layer is off unless the tunnel is configured, so the service
    # exists only when the hostname, the id and the secret are all
    # there. But the credentials file itself is not Nix-managed — it
    # crosses with the tree — and the tree might not have been cooked.
    # So the file might not be on the box even though the service is.
    #
    # Without a condition, systemd refuses to load the credential and
    # the unit fails; and the module sets Restart=on-failure with no
    # RestartSec, so systemd's default of a tenth of a second applies
    # and the box spends the rest of its life failing every hundred
    # milliseconds.
    #
    # With the condition, the unit is skipped, and says so once. With
    # the delay, a failure that does happen is not a hot spin.
    systemd.services."cloudflared-tunnel-${tunnelName}" = {
      # The raw systemd settings, which NixOS does not have an option
      # for: ConditionPathExists and RestartSec are systemd's own, and
      # they go in the unit's [Service] section as they are.
      extraConfig = ''
        ConditionPathExists=/etc/cloudflared/hydra.json
        RestartSec=30
      '';
    };
  };
}
