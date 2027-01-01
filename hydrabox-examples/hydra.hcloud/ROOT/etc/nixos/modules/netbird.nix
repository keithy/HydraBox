# The netbird layer.
#
# This is how the host is reached from inside the lab. `netbird`
# runs on the box, joins a WireGuard mesh, and the peers on that mesh
# reach the box through it. So the box needs no port open to the
# world and no name published on it.
#
# It is the same idea as the cloudflared layer, and the difference is
# where the traffic goes. A tunnel carries it to the edge and back
# down to the one box; a mesh carries it directly between the peers,
# and the edge is not in the path at all.
#
# ## The mesh is the publication
#
# The publication option says how a client reaches in. For a mesh
# there is nothing to say: the mesh resolves the name itself, and
# the name is the mesh's own registration. So the option is two
# functions that do nothing, and what this layer does is the other
# half — the connector that runs on the box.
#
# ## The setup key
#
# The client joins the mesh with a setup key: a secret that says
# "this machine may join, once". It is the mesh's credential for the
# box, and it is in the box's tree, cooked from the estate's secrets
# file by way of mise — the same way the tunnel's secret is, and for
# the same reason. A secret in a flake is a secret in the nix store,
# and the store is what the snapshot keeps.
#
# The key is passed to the unit as a systemd credential rather than
# read from a path, so it is in the credential store and not in a
# file anybody can read.
#
# The module's option for it is a STRING and not a path, which is why
# it can name the tree's file at all: a path option's value is copied
# into the nix store, and that would put the key in it.

{ config, lib, pkgs, ... }:

let
  # The management server — the one that says who may join.
  #
  # This is NetBird Cloud's. It is where the mesh's membership is
  # decided and where the peers' keys are registered; the traffic
  # itself does not go through it, because the traffic is WireGuard,
  # peer to peer. So the mesh is inside the lab even though this is
  # not.
  managementURL = "https://api.netbird.io";

  # The setup key, in the tree.
  #
  # The tree is what becomes the system's root, so this is a path on
  # the installed system — and not a path in the store.
  setupKeyFile = "/etc/netbird/setup-key.txt";

  # The peer name is the box's own name.
  #
  # NetBird registers the peer under the name the client sends, which
  # is the machine's hostname, so the box is "hydra" in the mesh as
  # it is everywhere else.
  peerName = config.networking.hostName;

  # The mesh is configured, or it is not.
  #
  # The layer is off unless the management server is named. There is
  # nothing else to check here — the setup key is not a fact this
  # layer can see, because it is a file on the box and this is
  # evaluated on the machine that builds the box.
  #
  # So a box that asked for this layer and has no setup key in its
  # tree gets a client that cannot log in, and the login service says
  # so. That is the honest signal: the tree is missing a file.
  configured = managementURL != "";
  enabled = configured;
in
{
  # The layer below.
  #
  # The flake names the chain, so this layer imports nothing — it is
  # given the layer below it by the output it belongs to. The
  # cloudflared layer is the same.
  imports = [
  ];

  # --- the mesh ----------------------------------------------------------

  config = lib.mkIf enabled {
    services.netbird.clients.hydra = {
      # The port the client listens on, for the peers that reach it
      # directly rather than through a relay.
      port = 51820;

      # The interface the mesh's WireGuard lives on.
      interface = "wt0";

      # The service's name, and the peer this client registers as.
      name = peerName;

      # The client runs as its own user, with the capabilities it
      # needs and nothing else.
      hardened = true;

      # Join with the setup key, unattended.
      #
      # The module makes a login service that runs "netbird up" and
      # hands it the key as a credential. The key is the tree's file,
      # and the tree is there at boot, so nothing has to wait for it.
      login.enable = true;
      login.setupKeyFile = setupKeyFile;

      # The management server, and the settings that come with it.
      #
      # The module writes this into the client's own configuration
      # file, so the client and this layer are told the same thing by
      # the same file.
      config = {
        ManagementURL = managementURL;
      };
    };
  };
}
