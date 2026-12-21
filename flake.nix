{
  description = "NixOS appliance with A/B system updates and container apps managed by Rugix";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-26.11";
    rugix = {
      url = "github:rugix/rugix/a93685d1bfd999eda9c0835672dd4cd3bcc0c38c";
      inputs.nixpkgs.follows = "nixpkgs";
    };
    rugix-admin = {
      url = "github:rugix/rugix-admin/207df4a3259f28cb0cd0da869056328e818952ba";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.rugix.follows = "rugix";
    };
    nexigon = {
      url = "git+https://github.com/nexigon/nexigon.git?rev=45b09b5ce707644884b92def00b81e3f1c997017";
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

      appliances = forLinuxSystems (
        system:
        self.nixosConfigurations.appliance.extendModules {
          modules = [ { nixpkgs.hostPlatform = system; } ];
        }
      );

      # Built on `buildSystem` for the platform of `appliance`.
      artifacts =
        buildSystem: appliance:
        let
          pkgs = nixpkgs.legacyPackages.${buildSystem};
          pythonWebApp =
            version:
            appliance.pkgs.callPackage ./apps/python-web-server {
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
            artifactsBySystem = forLinuxSystems (system: artifacts buildSystem appliances.${system});
            suffixed =
              architecture: system:
              lib.mapAttrs' (name: lib.nameValuePair "${name}-${architecture}") artifactsBySystem.${system};
          in
          artifactsBySystem.${buildSystem} // lib.concatMapAttrs suffixed architectures
        )
        # Building on macOS needs an aarch64-linux builder.
        // {
          aarch64-darwin = self.packages.aarch64-linux;
        };

      checks = forLinuxSystems (
        system:
        let
          pkgs = nixpkgs.legacyPackages.${system};
          testAppliance = appliances.${system}.extendModules {
            modules = [ ./tests/lifecycle/appliance.nix ];
          };
          lifecycle = pkgs.callPackage ./tests/lifecycle {
            mkBundle = rugix.lib.mkBundle { inherit pkgs; };
            appliance = testAppliance;
            productionProduct = appliances.${system}.config.services.rugix.ctrlSettings.product;
            artifacts = artifacts system testAppliance;
          };
        in
        {
          slot-selection = pkgs.callPackage ./tests/slot-selection.nix {
            appliance = appliances.${system};
          };
          inherit lifecycle;
          inherit (lifecycle) demo;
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
