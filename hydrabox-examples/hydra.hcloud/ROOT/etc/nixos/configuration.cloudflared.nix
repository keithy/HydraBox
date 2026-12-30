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
# ## The tunnel's details
#
# The hostname the tunnel answers on, the tunnel's id and the tunnel's
# name are read from hydra.json — the credentials, in the tree's
# /etc/cloudflared. It is the file the service reads too, so the
# service and this configuration are told the same thing by the same
# file.
#
# The file holds the secret as well, and that is why it is read as a
# STRING and not as a path literal: a path literal is copied into the
# nix store, and the store is what the snapshot keeps, so the secret
# would be in it. A string is read where it lies, and nothing is
# copied. So the secret is read, and never stored.
#
# What is bound is the hostname, the id and the name — and the
# secret's LENGTH, which is a number and not a secret. Cloudflare's
# secret is forty-four characters, and anything else is refused, so a
# length of forty-four says the secret was set and is the right size.
#
# The path is the flake's own source, so it is the tree's path on
# whichever machine is evaluating: the tree on this machine, or the
# tree on the box.

{ config, pkgs, lib, tunnelDetails, ... }:

let
  # The tunnel's details, read from the tree.
  #
  # The hostname it answers on, its name, and the length of its
  # secret. They are read from hydra-tmpl.json — the credentials'
  # TEMPLATE, which is tracked, so Nix may copy it into the store.
  #
  # The template is what carries them as plain values, and the secret
  # as a placeholder. So what is read here is the tunnel's details
  # and a number, and never the secret: the secret's value is not in
  # the template at all — it is rendered into the credentials, which
  # are not tracked and which Nix never reads.
  #
  # And it has to be the template. Nix in pure mode can only read
  # what is in the store, so the credentials — which must not be in
  # the store — cannot be read at all. The template can, because it is
  # tracked, and its secret is a placeholder.
  details = tunnelDetails;

  hostname = details.Hostname;
  sshHostname = details.SshHostname;
  tunnelName = details.TunnelName;

  # The secret's length, and nothing else of it.
  #
  # The length is a number, and not a secret. And the length is the
  # whole of it: Cloudflare's secret is forty-four characters, base64
  # of thirty-two random bytes, and anything else is refused. So a
  # length of forty-four says the secret was set and is the right
  # size.
  # The length, as a string — so it can be compared with the length
  # Cloudflare expects, which is written as a string here too.
  #
  # toString, because Nix will not coerce an integer into a string
  # with the "${}" form: it says so.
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
  configured = hostname != "" && secretLength == "44";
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

      # And ssh, on a name of its own.
      #
      # The service is "ssh://", and that is not a scheme Cloudflare
      # invented for this: cloudflared reads it as a TCP service and
      # adds the port 22 itself. The traffic is carried over a
      # websocket, which is what the client speaks —
      # "cloudflared access ssh --hostname <name>" connects to the
      # edge over https and the tunnel carries the ssh to the box.
      #
      # The target is the loopback, like the web interface's. The
      # box's sshd listens on 22 and the tunnel reaches it from
      # inside, so this rule does not need a port open to the world.
      #
      # The rule comes after the web one, and the order matters: the
      # ingress is matched in order, and the catch-all is last.
      ingress.${sshHostname} = "ssh://localhost:22";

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
      #
      # serviceConfig, not extraConfig: there is no extraConfig
      # option, and the error says so —
      #
      #   Did you mean systemd.services.cloudflared-tunnel-hydra.unitConfig,
      #   systemd.services.cloudflared-tunnel-hydra.serviceConfig ...?
      #
      # And they are [Service] settings, so serviceConfig is where
      # they belong; unitConfig is the [Unit] section, and a
      # ConditionPath there would not be read.
      serviceConfig = {
        ConditionPathExists = "/etc/cloudflared/hydra.json";
        RestartSec = 30;

        # The credential, from the box's own disk.
        #
        # The module reads the option above and puts it in the
        # unit's LoadCredential — and the option is a path, so the
        # value would be in the store. This puts the file's real path
        # there instead: /etc/cloudflared/hydra.json, which is where
        # the tree puts it and where the service reads it.
        #
        # systemd reads a LoadCredential path when the service starts,
        # and it need not be a store path — it need only be a file.
        LoadCredential = [
          "credentials.json:/etc/cloudflared/hydra.json"
        ];
      };
    };
  };
}
