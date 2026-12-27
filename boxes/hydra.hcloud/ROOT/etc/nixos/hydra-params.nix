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
  services.hydra.hydraURL = "https://hydra.angelic.cloud";
  services.hydra.notificationSender = "hydra@angelic.cloud";
}
