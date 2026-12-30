# The base layer.
#
# What every HydraBox host wants, whatever else it is.
#
# It sits between the box and the services: the box is the floor —
# what the host is, as a machine — and this is what every host of this
# kind has on it. The estate's own base holds the same kind of thing,
# and the estate names its layers the same way.
#
# A Hydra host is rented, converted, built on, and parked. It is not
# a server anybody administers, so this is not the estate's base
# wholesale — it is the part of it that a build host wants.
#
# Two things live here:
#
#   * the packages — the tools that make a box diagnosable, and an
#     editor for the configuration at /etc/nixos
#   * the diagnostics — a build host that misbehaves is a build host
#     somebody ssh's into once, and these are what they want to know
#
# What is not here is worth saying too: not sops, because the box's
# secrets are not on the box — the credentials are cooked on the
# machine that rents it and land in the tree — and not the estate's
# nixos-cmd machinery, because a rented build host has no command
# pack and no management host behind it.

{ config, lib, pkgs, ... }:

{
  # The layer below.
  #
  # Each layer imports the one below it, so the chain is in the files
  # where a person reads it — and this layer is complete on its own.
  # The estate's layers are chained the same way.
  imports = [
    ./configuration.box.nix
    ./modules/rescue_sshd.nix
  ];

  # --- the packages and the diagnostics -------------------------------------

  environment.systemPackages = with pkgs; [
    # What the host reaches the world with.
    git
    jq
    curl

    # The editor, for the configuration at /etc/nixos.
    nano

    # The search, for the configuration and the logs.
    ripgrep

    # The processes. A build that hangs is a build somebody has to
    # find out what it is doing, and these are how.
    htop
    lsof
    tree
    pv

    # The disk. The store is what parking preserves and what fills
    # up, and ncdu is how you see it.
    ncdu

    # The root user's profile, and where it lands.
    #
    # It is /etc/nixos, because that is where the box's configuration
    # is — it is the tree that becomes the system's root — and that
    # is what somebody ssh'ing into the box wants to read.
    #
    # It is a file with a destination, rather than an entry in
    # environment.etc: that option's source is a PATH, so a script's
    # text is not what it takes. The estate's own root layer does it
    # this way — writeTextFile with a destination — and that is the
    # shape to follow.
    (writeTextFile {
      name = "box-bash-profile";
      text = ''
        if [ -f /etc/profile ]; then
            . /etc/profile
        fi
        cd /etc/nixos
      '';
      destination = "/root/.bash_profile";
    })

    # The store's own report.
    #
    # The store is the reason this tool exists: it holds the built
    # artefacts and the substituted paths they depend on, it is what
    # parking keeps, and it is what fills a disk. So its size, the
    # room left on it, and how many generations have piled up are the
    # things worth knowing — along with what the memory and the swap
    # are doing, because a build host is short of both.
    (writeShellScriptBin "hydra-box-store" ''
      printf '  store size:   %s\n' "$(du -sh /nix 2>/dev/null | cut -f1)"
      printf '  store free:   %s of %s\n' \
        "$(df -h /nix 2>/dev/null | awk 'NR==2{print $4}')" \
        "$(df -h /nix 2>/dev/null | awk 'NR==2{print $2}')"
      printf '  generations:  %s\n' \
        "$(nix-env -p /nix/var/nix/profiles/system --list-generations 2>/dev/null | wc -l | tr -d ' ')"
      printf '  swap:         %s\n' \
        "$(free -h 2>/dev/null | awk '/^Swap:/ {print $2" of "$3" used"}')"
      printf '  memory:       %s\n' \
        "$(free -h 2>/dev/null | awk '/^Mem:/ {print $3" of "$2" used"}')"
    '')
  ];

  # --- the root user ------------------------------------------------------

  # The root user's profile, and where it lands.
  #
  # It is /etc/nixos, because that is where the box's configuration
  # is — it is the tree that becomes the system's root — and that is
  # what somebody ssh'ing into the box wants to read.
  users.users.root.shell = pkgs.bashInteractive;

  # The root user's profile, and where it lands.
  #
  # It is /etc/nixos, because that is where the box's configuration
  # is — it is the tree that becomes the system's root — and that is
  # what somebody ssh'ing into the box wants to read.
  #
  # It is a file with a destination, rather than an entry in
  # environment.etc: that option's source is a PATH, so a script's
  # text is not what it takes. The estate's own root layer does it
  # this way — writeTextFile with a destination — and that is the
  # shape to follow.
}
