{
  description = "NixOS appliance with A/B system updates and container apps managed by Rugix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.05";
    rugix = {
      url = "github:rugix/rugix/v1.5.1";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rugix-admin = {
      url = "github:rugix/rugix-admin/v0.6.0";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rugix.follows = "rugix";
    };
    nexigon = {
      url = "git+https://github.com/nexigon/nexigon.git?ref=refs/tags/v0.7.0";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      rugix,
      rugix-admin,
      nexigon,
    }:
    let
      inherit (nixpkgs) lib;

      architectures = {
        x86_64 = "x86_64-linux";
        aarch64 = "aarch64-linux";
      };
      linuxSystems = lib.attrValues architectures;
      forLinuxSystems = lib.genAttrs linuxSystems;
      forAllSystems = lib.genAttrs (linuxSystems ++ [ "aarch64-darwin" ]);

      treefmtFor = system: nixpkgs.legacyPackages.${system}.callPackage ./treefmt.nix { };

      applianceFor =
        system:
        self.nixosConfigurations.appliance.extendModules {
          modules = [ { nixpkgs.hostPlatform = system; } ];
        };

      # Factory image, system bundles, and app bundles of an appliance
      # configuration, packaged on `buildSystem`.
      artifacts =
        buildSystem: appliance:
        let
          pkgs = nixpkgs.legacyPackages.${buildSystem};
          targetPkgs = nixpkgs.legacyPackages.${appliance.pkgs.stdenv.hostPlatform.system};
          pythonWebApp =
            version:
            targetPkgs.callPackage ./apps/python-web-server {
              mkComposeBundle = rugix.lib.mkComposeBundle { inherit pkgs; };
              inherit version;
            };
        in
        import ./appliance/releases.nix {
          inherit (pkgs) lib runCommand;
          mkBundle = rugix.lib.mkBundle { inherit pkgs; };
          inherit (rugix.packages.${buildSystem}) rugix-bundler;
          inherit appliance;
        }
        // {
          python-web-app-v1 = pythonWebApp "1.0.0";
          python-web-app-v2 = pythonWebApp "2.0.0";
        };
    in
    {
      nixosConfigurations.appliance = lib.nixosSystem {
        modules = [
          rugix.nixosModules.rugix
          rugix-admin.nixosModules.rugix-admin
          nexigon.nixosModules.nexigon-agent
          {
            nixpkgs.overlays = [
              rugix.overlays.default
              rugix-admin.overlays.default
              nexigon.overlays.default
            ];
          }
          ./appliance
        ];
      };

      packages =
        forLinuxSystems (
          buildSystem:
          let
            suffixed =
              architecture: system:
              lib.mapAttrs' (name: lib.nameValuePair "${name}-${architecture}") (
                artifacts buildSystem (applianceFor system)
              );
          in
          artifacts buildSystem (applianceFor buildSystem) // lib.concatMapAttrs suffixed architectures
        )
        # A Linux builder does the work; the outputs are the same.
        // {
          aarch64-darwin = self.packages.aarch64-linux;
        };

      checks = forLinuxSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          testAppliance = (applianceFor system).extendModules {
            modules = [ ./tests/lifecycle/appliance.nix ];
          };
        in
        {
          slot-selection = pkgs.callPackage ./tests/slot-selection.nix {
            appliance = applianceFor system;
          };
          lifecycle = pkgs.callPackage ./tests/lifecycle {
            appliance = testAppliance;
            artifacts = artifacts system testAppliance;
          };
          formatting = (treefmtFor system).check self;
        }
      );

      formatter = forAllSystems treefmtFor;

      apps = forLinuxSystems (system: {
        default = {
          type = "app";
          program = lib.getExe self.checks.${system}.lifecycle.demo;
          meta.description = "Interactive demo of the appliance lifecycle";
        };
      });
    };
}
