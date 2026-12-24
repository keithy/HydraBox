# The box's disk.
#
# disko declares what the disk is: a GPT partition table, an EFI
# system partition for the bootloader, and the root filesystem. The
# nixos-anywhere conversion writes this onto the box's disk, so the
# host that comes out is *declared* rather than whatever the
# provider's image happened to leave behind.
#
# The layout is the standard one from the nixos-anywhere examples: a
# GPT that boots on both EFI and BIOS, an ESP mounted at /boot, and
# the rest of the disk as the root filesystem.

{ lib, ... }:

{
  disko.devices = {
    disk.disk1 = {
      # The Hetzner cloud gives /dev/sda. The arm boxes get /dev/nvme0n1,
      # and the box's own configuration says which.
      device = lib.mkDefault "/dev/sda";
      type = "disk";
      content = {
        type = "gpt";
        partitions = {
          # The BIOS boot partition. It is what makes the disk bootable
          # on a BIOS system; on an EFI system it is unused.
          boot = {
            name = "boot";
            size = "1M";
            type = "EF02";
          };
          # The EFI system partition, where the bootloader goes.
          esp = {
            name = "ESP";
            size = "500M";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
            };
          };
          root = {
            name = "root";
            size = "100%";
            content = {
              type = "filesystem";
              format = "ext4";
              mountpoint = "/";
              mountOptions = [ "defaults" ];
            };
          };
        };
      };
    };
  };
}
