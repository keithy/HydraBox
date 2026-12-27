# The box's own configuration.
#
# This is the box layer: what this host is, as a machine. Its name,
# how it is reached, what it has on it. Not what it does — the Hydra
# services are the layer above.
#
# It is a module of the flake beside it, and the flake is what
# nixos-anywhere installs onto the box. The other modules of the
# flake are the Hydra layer, and the disk: disko.nix says what the
# disk is.
#
# The box is a rented one. It is destroyed and reified, and the
# provider reuses the address, so nothing here may assume it is the
# machine that was there before.

{ config, pkgs, lib, modulesPath, disko, ... }:

{
  # The hardware, from the profile rather than from a generated file.
  #
  # The generated hardware configuration declares the filesystems as
  # well — and disko declares them too, and two declarations of the
  # same thing is a conflict: the install fails with "conflicting
  # definition values" unless one of them gives way. disko's is the
  # right one, because it is the declared layout, and it is what the
  # snapshot captures.
  #
  # So the generated file is not imported. The qemu-guest profile
  # carries the kernel modules and the initrd's knowledge of the
  # virtio devices, and it is what the nixos-anywhere examples use
  # for the same reason.
  imports = [
    # The disk.
    #
    # The disko module, and the layer that says what this box's disk
    # is. They are here, in the floor, because the disk belongs to the
    # box — it is what the box is, as a machine — and because the
    # layers above take the box's module list, so a layer that is not
    # in the floor is a layer nothing inherits.
    #
    # The module is the disko input's, so the flake passes it in: it
    # is a flake input, and a module cannot reach one on its own.
    (modulesPath + "/installer/scan/not-detected.nix")
    (modulesPath + "/profiles/qemu-guest.nix")
    disko.nixosModules.disko
    ./disko.nix
  ];

  # The boot loader.
  #
  # The box is a UEFI machine, and the firmware boots the EFI system
  # partition — so the boot loader has to be installed there, or the
  # firmware falls through to its own shell and the box stops
  # there:
  #
  #   UEFI Interactive Shell v2.2
  #   Press ESC in 1 seconds to skip startup.nsh or any other key to continue.
  #
  # systemd-boot is the one, and the ESP is already mounted at /boot
  # by the disk layout, which is where it wants to be.
  #
  # The configuration limit is the number of boot entries kept. The
  # default is 100, and a box that is converted often accumulates
  # them; the estate keeps six.
  boot.loader.systemd-boot = {
    enable = true;
    configurationLimit = 6;
  };

  networking.hostName = "hydra";

  # The disk, and where it is.
  #
  # The disko module declares the layout and defaults the device to
  # /dev/sda, which is what Hetzner's images give. The AWS images
  # give /dev/nvme0n1, so the box says which it has — the default is
  # a default for a reason.
  disko.devices.disk.disk1.device = "/dev/nvme0n1";

  # The host is reached over ssh, and the key is the box's own — the
  # one the provider injects and that the remote configuration uses.
  # Without it the box cannot be reached after the conversion, because
  # the conversion replaces the whole operating system, keys and all.
  services.openssh.enable = true;

  # The users, and the key.
  #
  # The AWS image puts the key-pair's public half in ROOT's
  # authorized keys — not ubuntu's — so root is the user ssh logs in
  # as. The ubuntu user is there for the sudo, and it gets the key
  # too, so the box can be reached as either.
  #
  # Hetzner's image has no ubuntu at all, so the key goes in root's
  # alone there.
  users.users.root.openssh.authorizedKeys.keys = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG0bPah98hBG77IeymnM1Nhe9Hl4RLN1caa5PwTzdUm hydrabox-key"
  ];

  users.users.ubuntu = {
    isNormalUser = true;
    extraGroups = [ "wheel" ];
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOG0bPah98hBG77IeymnM1Nhe9Hl4RLN1caa5PwTzdUm hydrabox-key"
    ];
  };

  services.openssh.settings.PermitRootLogin = "yes";

  # Zram — compressed swap in RAM.
  #
  # The estate's boxes have it in their ply, and it is the same
  # answer here: a machine that is short of memory is better with
  # compressed swap than with none, because the pages it swaps are
  # mostly compressible.
  #
  # The priority is raised because the default of 5 is lower than a
  # disk swap's, and the option says it should be higher — so that
  # the zram is filled before the disk is. A box that has both would
  # otherwise swap to the disk first, which is the slower of the two.
  zramSwap = {
    enable = true;
    priority = 100;
  };

  environment.systemPackages = with pkgs; [
    git
    jq
    curl
  ];

  # --- the module's own bookkeeping -----------------------------------

  system.stateVersion = "26.11";
}
