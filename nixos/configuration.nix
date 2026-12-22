# The Hydra host's configuration.
#
# This is the *host's* configuration, not the project's. It says what
# the host is — a Hydra CI server — and not what it builds. The
# project's own flake is what Hydra builds, and the two must not be
# confused: this file is HydraBox's, and it never goes near the
# project.
#
# It is pushed to the host's /etc/nixos/configuration.nix and the
# host is rebuilt with it. The rebuild is what installs Hydra, and
# the Hydra services come up with the host.

{ config, pkgs, lib, ... }:

{
  # --- the imports ------------------------------------------------------

  # The NixOS module tree.
  #
  # The conversion leaves a configuration that imports nothing but
  # its own hardware configuration, and a rebuild against that finds
  # no modules at all — every option is unknown. So the module tree
  # is imported here, and it is the same import the conversion is
  # given: <nixpkgs/nixos>.
  imports = [
    <nixpkgs/nixos>
    ./hardware-configuration.nix
  ];

  # --- the host -------------------------------------------------------

  # The host is a build machine, so it is trusted: it runs the
  # builds, and the builds are the estate's own.
  nix.settings.trusted-users = [ "root" "@hydra" "@hydra-builder" ];

  # Hydra builds in /nix/store, and the store is what the snapshot is
  # for. It is given room.
  fileSystems."/nix".device = "/dev/disk/by-label/nixos";
  boot.loader.grub.enable = true;
  boot.loader.grub.device = "/dev/sda";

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
  services.openssh.enable = true;
  services.openssh.settings.PermitRootLogin = "yes";

  # The store is on the root disk, which is what the snapshot
  # captures. That is the whole point of parking.
  environment.systemPackages = with pkgs; [
    git
    jq
    curl
  ];

  # --- the module's own bookkeeping -----------------------------------

  system.stateVersion = "25.05";
}
