# Production configuration of the appliance. Every image and update bundle of
# this example derives from it.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
{
  imports = [
    "${modulesPath}/profiles/image-based-appliance.nix"
    "${modulesPath}/profiles/headless.nix"
    "${modulesPath}/profiles/perlless.nix"
    "${modulesPath}/profiles/qemu-guest.nix"
    ./ab-layout.nix
  ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  system.stateVersion = "26.05";
  system.image = {
    id = "appliance";
    version = lib.mkDefault "1";
  };
  networking.hostName = "appliance";

  appliance.layout = {
    storeSlotSize = "2G";
    rootSize = "5G";
    bootMenuTimeout = 3;
  };

  boot.kernelParams = [
    (if pkgs.stdenv.hostPlatform.isx86_64 then "console=ttyS0,115200" else "console=ttyAMA0,115200")
  ];

  # The appliance is headless: nobody logs in and nobody escalates privileges.
  # NixOS refuses configurations without a way to log in, because on a
  # workstation that is almost always a mistake. Here it is the point.
  users.allowNoPasswordLogin = true;
  security.sudo.enable = false;
  system.disableInstallerTools = true;

  environment.systemPackages = [ pkgs.curl ];

  services.rugix = {
    enable = true;
    apps.dockerCompose.enable = true;
    daemon = {
      enable = true;
      features = {
        systemCommit = true;
        systemReboot = true;
        appLifecycle = true;
      };
    };
  };

  services.rugix-admin.enable = true;

  services.nexigon-agent = {
    enable = true;
    provisioning = {
      enable = true;
      openFirewall = true;
    };
    settings = {
      integrations.rugix = {
        system-updates = {
          enabled = true;
          asset = "update.rugixb";
          use-bundle-hash = true;
        };
        apps = {
          enabled = true;
          use-bundle-hash = true;
        };
      };
      exports = [
        {
          protocol = "http";
          name = "rugix-admin";
          inherit (config.services.rugix-admin) port;
        }
        {
          protocol = "http";
          name = "python-web-server";
          port = 8080;
        }
      ];
    };
  };
}
