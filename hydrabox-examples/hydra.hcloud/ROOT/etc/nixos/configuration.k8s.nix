# The Kubernetes layer.
#
# This is what the host *is*, when it is a Kubernetes node as well as
# a Hydra CI server. It is the third layer: the box underneath, the
# Hydra services on top, and this in between.
#
# It is opt-in. The flake offers two outputs — `hydra` and
# `hydra-k8s` — and the box says which one it is, in its meta:
#
#     meta.nixosOutput = "hydra-k8s"
#
# So the box stays a plain Hydra host unless it asks for this, and
# nothing here is installed on a box that has not asked.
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
    ./configuration.hydra.nix
  ];

  # --- the cluster -----------------------------------------------------

  # k3s, as a single node: the server and the agent in one, with an
  # embedded datastore.
  #
  # It is a demonstration that the layering composes, so it is the
  # smallest thing that is really a cluster. The estate has no
  # Kubernetes yet, and this is not where it starts — it is where it
  # could.
  services.k3s = {
    enable = true;
    role = "server";
  };

  # --- the container runtime -------------------------------------------

  # The runtime the node's containers run on. Podman is the estate's
  # choice, and it is what the estate's other work already runs on.
  virtualisation.oci-containers.backend = "podman";

  # --- the node -------------------------------------------------------

  # A node needs the kernel modules the runtime and the networking
  # need. They are declared here rather than left to the kernel's
  # guess, because a node that boots without them is a node that fails
  # later and further away.
  boot.kernelModules = [
    "overlay"
    "br_netfilter"
    "nf_conntrack"
  ];

  # An indented string, not a doubled-quoted one: Nix does not
  # continue a "..." string over the following lines, so the lines
  # after it were read as expressions — and "options" is not a
  # variable.
  boot.extraModprobeConfig = ''
    options br_netfilter
    options nf_conntrack
  '';

  # The node's own directories. They are on the root filesystem,
  # because the disk declaration does not give them volumes of their
  # own — the disk is the box's, it is declared in disko.nix, and a
  # layer that invented a partition the disk does not have would leave
  # the host with a filesystem it could not mount.
  #
  # A node whose pods need their own volumes wants a disk layer to
  # declare them, beside disko.nix.
  #
  # They are made by tmpfiles rather than linked into /etc, because
  # they are runtime directories and /etc holds the configuration.
  systemd.tmpfiles.rules = [
    "d /var/lib/kubelet 0755 root root -"
    "d /var/lib/containers 0755 root root -"
  ];
}
