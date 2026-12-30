# sshd-rescue.nix — a second sshd, for when the first one will not do.
#
# A box that cannot be reached over ssh cannot be fixed over ssh.
# That is the whole problem with a single daemon: when it is the
# thing that is broken, there is no way in to look at it, and the only
# way out is a rescue system or a console.
#
# So there are two. This one is independent of the other in every way
# that matters: it has a configuration of its own, it logs at a
# verbosity that says what it thinks of a key, and it runs on a port
# of its own. If the main sshd's configuration is wrong, this one is
# not, and it is still there to be looked at.
#
# It is not a way in for everyone. It takes the same keys, from the
# same place, and it accepts the same users. What it adds is the
# ability to see WHY a key was refused — and the refusal of a key is
# otherwise silent, and it is not always what it looks like.
#
# ## How it gets to a box
#
# The library holds the canonical file and a box takes a copy of it
# into its own tree — the estate's "drag and drop". The copy is what
# the box's configuration imports; there is no switch to set and no
# option to read.
#
# It is here in the library and not in the estate, because no box
# wants it yet. It is here in case one does.
#
# ## The refusal of a key says very little
#
# "Permission denied" is what ssh says when the key was refused, and
# it is the same whether the key is wrong, the authorized_keys file is
# missing, or the path to it is not one sshd is willing to read.
#
# The last of those is the one that costs the most, because nothing
# about it looks like a permissions problem. sshd's StrictModes
# refuses a key when any directory on the path to the authorized_keys
# file is not root-owned or is writable by anyone else — and the
# directories on that path are / and /etc, which nobody thinks to look
# at. The key is right, the file is right, the file's mode is right,
# and the ssh still refuses it, and the message says nothing at all
# about the directory that is the cause.
#
# So this one logs at DEBUG3, which says what it found:
#
#   matching key found: ED25519 SHA256:...
#   Accepted publickey for root
#
# and, when it refuses:
#
#   Authentication refused: bad ownership or modes for directory /etc
#
# That second line is the whole value of this module. It took a
# second daemon with a configuration of its own to find it, after an
# afternoon of looking in the wrong place.
#
# ## UsePAM is not optional here
#
# Root's shadow entry is "!" — the account is locked, which is
# NixOS's default and is not a mistake. OpenSSH refuses a locked
# account before it reads a single key, and the refusal says "invalid
# user root", which reads like a broken key rather than a locked
# account.
#
# With UsePAM, the account check is PAM's, and PAM honours
# PermitRootLogin. The main sshd has UsePAM yes; this one must too,
# or it will refuse the very key it exists to diagnose — and it will
# do so with a message that points at the wrong thing entirely.

{ config, pkgs, lib, ... }:

{
  # The port is opened here.
  #
  # The firewall is the estate's boundary, and a box that is behind
  # an edge does not open ports for itself — but this one is the
  # box's own way in, and it is opened for the same reason sshd's own
  # port is.
  networking.firewall.allowedTCPPorts = [ 2222 ];

  # Its configuration, which is its own.
  #
  # Not the one NixOS generates: that is the thing that may be
  # broken, and a rescue that reads the broken thing is no rescue at
  # all.
  environment.etc."ssh/sshd_config_rescue".text = ''
    Port 2222
    HostKey /etc/ssh/ssh_host_ed25519_key
    LogLevel DEBUG3
    PidFile /run/sshd-rescue.pid
    PermitRootLogin yes
    UsePAM yes
    AuthorizedKeysFile /etc/ssh/authorized_keys.d/%u
  '';

  # And the daemon.
  #
  # The host key is the main sshd's, so a key that works on one works
  # on the other and the known_hosts entry is the same.
  systemd.services.sshd-rescue = {
    description = "SSH Rescue Daemon — a second way in, when the first will not do";
    wantedBy = [ "multi-user.target" ];
    after = [ "network.target" ];

    serviceConfig = {
      ExecStart = "${pkgs.openssh}/bin/sshd -D -e -f /etc/ssh/sshd_config_rescue";
      Restart = "on-failure";
    };
  };
}
