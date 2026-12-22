# The Hydra host's configuration.
#
# This is the *host's* configuration, not the project's. It says what
# the host is — a Hydra CI server — and not what it builds. The
# project's own flake is what Hydra builds, and the two must not be
# confused: this file is HydraBox's, and it never goes near the
# project.
#
# It is a module of the flake beside it, and the flake is what
# nixos-anywhere installs onto the box. The disk is the flake's other
# module: disko.nix says what the disk is.
#
# The hardware configuration is generated during the install, and is
# imported here. Without it the boot is left to guess, and a box that
# does not boot is a box that has to be thrown away.

{ config, pkgs, lib, ... }:

{
  imports = [
    ./hardware-configuration.nix
  ];

  # --- the host -------------------------------------------------------

  # The host is a build machine, so it is trusted: it runs the
  # builds, and the builds are the estate's own.
  nix.settings.trusted-users = [ "root" "@hydra" "@hydra-builder" ];

  # --- Hydra ----------------------------------------------------------

  services.hydra.enable = true;

  # The web interface, and the websocket server that streams the
  # build logs into it.
  services.hydra.ws.enable = true;
  services.hydra.port = 3000;
  services.hydra.listenHost = "0.0.0.0";

  # The build agent. This is the thing that runs the derivations, and
  # it connects back to the queue runner.
  services.hydra-builder.enable = true;

  # The queue runner's gRPC endpoint, and the builder's address for
  # it. They are set together, because they are two ends of one
  # connection and a builder pointing at the wrong port is a build
  # that never starts.
  services.hydra.queueRunner.grpc.address = "127.0.0.1";
  services.hydra.queueRunner.grpc.port = 50051;
  services.hydra-builder.queueRunnerAddr = "127.0.0.1:50051";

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

  # --- the box --------------------------------------------------------

  networking.hostName = "hydra";

  # The host is reached over ssh, and the key is the box's own — the
  # one the provider injects and that the remote configuration uses.
  # Without it the box cannot be reached after the conversion, because
  # the conversion replaces the whole operating system, keys and all.
  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG0bPah98hBG77IeymnM1Nhe9Hl4RLN1caa5PwTzdUm hydrabox-key"
  ];

  environment.systemPackages = with pkgs; [
    git
    jq
    curl
  ];

  # --- the module's own bookkeeping -----------------------------------

  system.stateVersion = "26.11";
}
