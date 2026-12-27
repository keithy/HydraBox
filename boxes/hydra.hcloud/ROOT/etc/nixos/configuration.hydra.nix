# The Hydra layer.
#
# This is what the host *does*: a Hydra CI server. The evaluator, the
# queue runner, the build agent and the web interface.
#
# It is a module of the flake beside it, and the flake is what
# nixos-anywhere installs onto the box. The box layer is the machine
# underneath it, and the disk is the flake's third module:
# disko.nix says what the disk is.
#
# The services here are the host's own — they are not the project's.
# The project's flake is what Hydra builds, and the two must not be
# confused: this file is HydraBox's, and it never goes near the
# project.

{ config, pkgs, lib, ... }:

{
  # The layer below.
  #
  # Each layer imports the one below it, so the chain is in the files
  # where a person reads it — and this layer is complete on its own.
  # The estate's layers are chained the same way.
  imports = [
    ./configuration.base.nix
  ];

  # The host is a build machine, so it is trusted: it runs the builds,
  # and the builds are the estate's own.
  nix.settings.trusted-users = [ "root" "@hydra" "@hydra-builder" ];

  services.hydra.enable = true;

  # The web interface, and the websocket server that streams the
  # build logs into it.
  services.hydra.ws.enable = true;
  services.hydra.port = 3000;
  services.hydra.listenHost = "0.0.0.0";

  # The base URL of the web interface. The module has no default for
  # it: it is what goes into the links in the notification emails,
  # and a module cannot know what the outside world calls this box.
  services.hydra.hydraURL = "http://hydra.hcloud:3000";

  # The sender of the notification emails, for the same reason. The
  # box does not send mail — there is no mail server on it, and the
  # notifications are noise for a box that builds things — but the
  # module needs an address to put in the From: field.
  services.hydra.notificationSender = "hydra@hydra.hcloud";

  # The build agent. This is the thing that runs the derivations, and
  # it connects back to the queue runner.
  services.hydra-builder.enable = true;

  # The queue runner's gRPC endpoint, and the builder's address for
  # it. They are set together, because they are two ends of one
  # connection and a builder pointing at the wrong port is a build
  # that never starts.
  #
  # The builder's address carries the scheme, and it must: a bare
  # "host:port" leaves the client to guess, and it guesses TLS — and
  # there is no certificate here, because the queue runner is only
  # reachable over the loopback.
  services.hydra.queueRunner.grpc.address = "127.0.0.1";
  services.hydra.queueRunner.grpc.port = 50051;
  services.hydra-builder.queueRunnerAddr = "http://127.0.0.1:50051";

  # The database is not declared here.
  #
  # The Hydra module imports the postgres module, and it enables
  # postgres itself when the database URL is the local one: it creates
  # the "hydra" database and the "hydra" user, and sets up the ident
  # map the services authenticate through. Declaring postgres here as
  # well would be saying it twice, and the URL would have to match
  # the module's exactly — the local one goes through the unix
  # socket, not through localhost.
  #
  # services.hydra.dbUrl = "postgres://hydra@%2Frun%2Fpostgresql:5432/hydra";

  # Hydra's own configuration, beyond the module's options.
  services.hydra.extraConfig = ''
    builder-restart-delay = 5
    manual-freeze = true
  '';
}
