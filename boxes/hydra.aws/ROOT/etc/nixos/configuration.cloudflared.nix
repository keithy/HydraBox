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
  hostname = "hydra.angelic.cloud";

  # The tunnel's id, and whether its secret was given.
  #
  # The id is cooked into the credentials file, and the file is what
  # the service reads — but a file that is not there, or a file with
  # nothing in it, is a service that cannot work. So the id is read
  # here too.
  #
  # The secret is NOT read here. It is a secret, and this file is in
  # the flake, and a secret in a flake is a secret in the nix store.
  # What is read is its LENGTH — which is a number, and not a secret.
  #
  # And the length is the whole of it: Cloudflare's secret is
  # forty-four characters, base64 of thirty-two random bytes, and
  # anything else is refused. So a length of forty-four says the
  # secret was set and is the right size.
  #
  # Nix cannot read the tree's files, so this is the only way the
  # layer can know whether the box was configured at all.
  tunnelId = "0d77f15f-c712-48ab-ac75-7bb352b756fb";
  secretLength = "44";

  # The tunnel's name. It is the module's name for the tunnel, and it
  # is also part of the unit's name — the module makes a unit called
  # cloudflared-tunnel-<name> for each tunnel it is told about. So it
  # is bound once, and both use it: two substitutions of the same
  # variable could disagree, and then the layer would be overriding a
  # unit that does not exist.
  tunnelName = "hydra";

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
      # The option is a PATH, and a path option's value is copied
      # into the nix store — so a path here would put the secret in
      # the store, and the store is what the snapshot keeps. That is
      # the one thing the credentials file exists to prevent.
      #
      # So the option is given a placeholder, and the unit's
      # LoadCredential is overridden below with the file's real path.
      # The placeholder is never read: the module uses the option to
      # build the LoadCredential line, and that line is replaced.
      #
      # The real path is the one the box's tree puts them at, and the
      # tree is what becomes the system's root — so it is a path on
      # the installed system, not in the store.
      credentialsFile = pkgs.writeText "placeholder" "";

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

      # The credential, from the box's own disk.
      #
      # The module reads the option above and puts it in the unit's
      # LoadCredential — and the option is a path, so the value would
      # be in the store. This puts the file's real path there
      # instead: /etc/cloudflared/hydra.json, which is where the
      # tree puts it and where the service reads it.
      #
      # systemd reads a LoadCredential path when the service starts,
      # and it need not be a store path — it need only be a file.
      serviceConfig.LoadCredential = [
        "credentials.json:/etc/cloudflared/hydra.json"
      ];
    };
  };
}
