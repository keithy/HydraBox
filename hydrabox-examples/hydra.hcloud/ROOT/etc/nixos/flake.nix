# The HydraBox host, as a flake.
#
# nixos-anywhere installs this onto the box over ssh: it partitions the
# disk with disko, and then installs this configuration. So the flake
# is the whole host — the disk and the system together.
#
# The configuration is the *host's*, not the project's. It says what
# the host is — a Hydra CI server — and not what it builds. The
# project's own flake is what Hydra builds.

{
  description = "HydraBox — the Hydra CI host";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    disko.url = "github:nix-community/disko";
    disko.inputs.nixpkgs.follows = "nixpkgs";
  };

  outputs =
    {
      self,
      nixpkgs,
      disko,
      ...
    }:
    {
      # The host, with nothing on it.
      #
      # The disk and the box layer, and no services. It is the floor
      # the other outputs are built on — they are this, plus their
      # layer — and it is what a box with too little memory for the
      # services can still install, so it says whether the disk and
      # the system are the problem, or the services.
      #
      # It is called box because that is what it holds: the box
      # layer, which is what this host is as a machine. The estate
      # names its own layers the same way.
      nixosConfigurations.box = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.box.nix ];
        # The disko input, for the box layer.
        #
        # The disko module is the input's own, and a module cannot
        # reach a flake input — so it is passed in, and the box layer
        # imports it.
        specialArgs = { inherit disko; };
      };

      # The host, with what every host of this kind has on it.
      #
      # The base — the packages and the diagnostics a build host
      # wants.
      #
      # Each output is one layer, and each layer imports the one
      # below it, so the chain is in the layer files where a person
      # reads it. The outputs are thin on purpose: they name their
      # layer and nothing more.
      nixosConfigurations.base = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.base.nix ];
        specialArgs = { inherit disko; };
      };

      # The host: a Hydra CI server.
      nixosConfigurations.hydra = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.hydra.nix
                    # ./modules/cloudflared.nix
                    ./modules/netbird.nix
        ];
        specialArgs = { inherit disko; };
      };

      # The host, as a Kubernetes node as well.
      #
      # The same host, with the Kubernetes layer added. It is opt-in:
      # the box names the output it wants, in its meta, and this is
      # the one that has Kubernetes in it.
      nixosConfigurations.hydra-k8s = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.hydra.nix  
                    ./modules/cloudflared.nix
                    ./configuration.k8s.nix ];
        specialArgs = { inherit disko; };
      };

      # The host, published through a Cloudflare tunnel.
      #
      # The same host, with the cloudflared layer added. It is
      # opt-in: the box names the output it wants, in its meta, and
      # this is the one that publishes itself through a tunnel.
      nixosConfigurations.hydra-cloudflared = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.hydra.nix  
                    ./modules/cloudflared.nix ];
        # The disko input and the tunnel's details, for the layers.
        #
        # The details are an input because that is the only way Nix
        # can read them in pure mode — and the layer reads the
        # hostname, the tunnel's name and the secret's length from
        # them, and none of those is secret.
        specialArgs = { inherit disko; tunnelDetails = self.tunnelDetails; };
      };

      nixosConfigurations.hydra-netbird = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.hydra.nix  
                    ./modules/netbird.nix ];
        
        specialArgs = { inherit disko;   };
      };

      # The tunnel's details.
      #
      # The hostname the tunnel answers on, the tunnel's name, and the
      # length of its secret. They are what the cloudflared layer
      # needs, and none of them is secret.
      #
      # They are here, in the flake, rather than in a file the layer
      # reads — because a file beside a flake cannot be read at all:
      # pure evaluation can only read what is in the store. The
      # secret is nowhere near: the credentials hold it, in the tree's
      # /etc/cloudflared, and they are untracked, and the service
      # reads them by filename. So the layer needs nothing of the
      # secret but its length, and the length is a number.
      tunnelDetails = {
        # The hostname the tunnel answers on — the ingress rule.
        Hostname = "hydra.angelic.cloud";

        # The hostname the tunnel answers on for ssh.
        #
        # A second name for the same box, and the tunnel carries it to
        # the box's sshd. It is a name of its own and not a path on
        # the first one, because Cloudflare routes a tunnel by
        # hostname: the ingress rules are matched against the name the
        # request arrived with.
        #
        # It is named for the box and the service, in that order, so
        # that everything under this box's name is together:
        # hydra.angelic.cloud is the web interface and
        # hydra-ssh.angelic.cloud is the ssh.
        #
        # ## It is one label deep, and that is not a choice
        #
        # The zone's certificate covers "*.angelic.cloud" and
        # "angelic.cloud" — and a wildcard covers ONE label. So
        # "hydra-ssh.angelic.cloud" has a certificate and
        # "ssh.hydra.angelic.cloud" does not, and the edge answers
        # the second with a TLS handshake failure:
        #
        #   tls: handshake failure
        #
        # The failure is at the edge, before any request reaches the
        # tunnel, so it looks like the tunnel is broken. It is not —
        # it is the certificate's depth.
        SshHostname = "hydra-ssh.angelic.cloud";

        # The tunnel's name. It is the module's name for the tunnel,
        # and it is part of the unit's name — the module makes a unit
        # called cloudflared-tunnel-<name> for each tunnel it is told
        # about. So it is bound once, and both use it: two
        # substitutions of the same variable could disagree, and then
        # the layer would be overriding a unit that does not exist.
        TunnelName = "hydra";

        # The length of the tunnel's secret, and nothing else of it.
        #
        # A length is a number, and not a secret. And the length is
        # the whole of it: Cloudflare's secret is forty-four
        # characters, base64 of thirty-two random bytes, and anything
        # else is refused. So a length of forty-four says the secret
        # was set and is the right size.
        SecretLength = 44;
      };

      # The hosts, as packages, for the boxes that want to build them.
      packages.x86_64-linux.box =
        self.nixosConfigurations.box.config.system.build.toplevel;
      packages.x86_64-linux.base =
        self.nixosConfigurations.base.config.system.build.toplevel;
      packages.x86_64-linux.hydra =
        self.nixosConfigurations.hydra.config.system.build.toplevel;
      packages.x86_64-linux.hydra-k8s =
        self.nixosConfigurations.hydra-k8s.config.system.build.toplevel;
      packages.x86_64-linux.hydra-cloudflared =
        self.nixosConfigurations.hydra-cloudflared.config.system.build.toplevel;
    };
}
