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
        modules = [ ./configuration.hydra.nix ];
        specialArgs = { inherit disko; };
      };

      # The host, as a Kubernetes node as well.
      #
      # The same host, with the Kubernetes layer added. It is opt-in:
      # the box names the output it wants, in its meta, and this is
      # the one that has Kubernetes in it.
      nixosConfigurations.hydra-k8s = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.k8s.nix ];
        specialArgs = { inherit disko; };
      };

      # The host, published through a Cloudflare tunnel.
      #
      # The same host, with the cloudflared layer added. It is
      # opt-in: the box names the output it wants, in its meta, and
      # this is the one that publishes itself through a tunnel.
      nixosConfigurations.hydra-cloudflared = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [ ./configuration.cloudflared.nix ];
        # The flake's own source, so the layer can find the tree's
        # files.
        #
        # The cloudflared layer reads the credentials from the tree —
        # the file the cook rendered beside it. It needs to know where
        # the tree is, and "this flake's own directory" is the answer
        # that works on whichever machine is evaluating: the tree on
        # this machine, or the tree on the box.
        specialArgs = { inherit disko self; };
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
