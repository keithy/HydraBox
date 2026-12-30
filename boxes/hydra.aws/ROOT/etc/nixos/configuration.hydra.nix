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
    ./hydra-params.nix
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

  # The web interface's URL, and the sender of the notification
  # emails, are in hydra-params.nix — this box's own facts, read
  # from the model by the cook step.

  # The build agent. This is the thing that runs the derivations, and
  # it connects back to the queue runner.
  services.hydra-builder.enable = true;

  # --- the mail transport ------------------------------------------------

  # Hydra sends a notification when a build finishes, and it does that
  # by running a program called `sendmail`.
  #
  # The module's default is the setuid Postfix wrapper — the wrapper is
  # setuid because Postfix's own sendmail is. There is no Postfix here,
  # and no local MTA, so the default has nothing to run.
  #
  # msmtp is the program instead. It speaks SMTP itself, so it needs
  # no local MTA and no setuid wrapper, and it is a sendmail-mode
  # program: it reads a message on stdin and uses the standard
  # sendmail exit codes. Hydra does not change to call it.
  #
  # The path is absolute, and it must be. Hydra's units run with
  # enableDefaultPath = false — "Hydra names every program it runs by
  # its own variable, never by PATH" — so a bare `msmtp` would not be
  # found, and the system sendmail wrapper would not be either.
  #
  # The module's `smtpHost` is NOT used, and must not be. Setting it
  # switches Hydra to its own SMTP transport, which bypasses sendmail
  # entirely — and that transport exposes no way to give it a
  # username or a password, so it could not authenticate to the relay.
  # One path, not two.
  services.hydra.sendmail = "${pkgs.msmtp}/bin/msmtp";

  # --- msmtp -------------------------------------------------------------

  # msmtp's own configuration, by the module nixpkgs provides.
  #
  # The module writes /etc/msmtprc, and msmtp reads it as its system
  # configuration — the package is built with --sysconfdir=/etc, so
  # that is where it looks. No --file flag is needed, and there could
  # not be one: Hydra's sendmail is a bare path, not a command line.
  programs.msmtp.enable = true;

  # The settings that apply to every account.
  #
  # tls on is not optional. The relay offers STARTTLS, and without it
  # the password would go over the wire in the clear. The trust file is
  # the system's certificate bundle, so the relay's certificate is
  # checked the way it should be.
  programs.msmtp.defaults = {
    tls = true;
    tls_trust_file = "/etc/ssl/certs/ca-certificates.crt";
    auth = true;
    port = 587;
  };

  # The account.
  #
  # It is named "default" because that is the account msmtp uses when
  # it is not told otherwise — and Hydra runs it as a bare program
  # path, with no arguments, so it cannot be told otherwise.
  #
  # The relay, the port and the account are this machine's, and they
  # come from the local mise configuration by way of the box's model.
  # The password is not here: it is a secret, and it is in the estate's
  # secrets file.
  programs.msmtp.accounts.default = {
    host = hydraParams.sendmailHost;
    user = hydraParams.sendmailUser;
    from = hydraParams.sendmailFrom;

    # The password is fetched by a command, not held in a value.
    #
    # msmtp's `passwordeval` names a program to run, and only runs it
    # when it needs the password. So the password is never a value in a
    # configuration file — it is a file, and the file is not in the nix
    # store. A secret in the store is a secret in the snapshot.
    #
    # The file must end with a newline, or msmtp reads the password and
    # the newline as one and the authentication fails.
    passwordeval = "cat /etc/msmtp-password";
  };

  # The password file is NOT declared here.
  #
  # The box's tree carries it — ROOT/etc/msmtp-password — and the tree
  # is what becomes the system's root, so the file is at
  # /etc/msmtp-password on the box. The conversion tars the tree into
  # the target filesystem, so it lands there.
  #
  # It is deliberately not an environment.etc file. environment.etc's
  # `source` is a path, and a path literal is copied into the nix
  # store — and the store is what the snapshot keeps. So declaring it
  # that way would put the password in the store, which is the one
  # thing this arrangement exists to avoid.
  #
  # The same reason the cloudflared layer reads its credentials as a
  # string rather than as a path.

  # The password file is a secret, so it is readable only by the Hydra
  # services and by root.
  #
  # The services run as hydra, hydra-www, hydra-queue-runner and
  # hydra-ws, and they are all in the hydra group — so the group is
  # the right thing to give the read to. Any other user on the box
  # cannot read it, and cannot use msmtp to send mail as the account.
  #
  # The mode and the group are set by a tmpfiles rule, and not by an
  # environment.etc declaration, because the file is the tree's own and
  # not a store path.
  #
  # A "z" line adjusts the mode and the ownership of a file that
  # exists — which is exactly what is wanted here: the tree put the
  # file there, and this says what it should be.
  #
  # The group is named rather than numbered, because the hydra group
  # has a computed gid and the conversion does not know it — it runs
  # before the system is built. A tmpfiles rule runs at boot, when the
  # group exists.
  systemd.tmpfiles.rules = [
    "z /etc/msmtp-password 0640 root hydra - -"
  ];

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
