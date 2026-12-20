{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  serialConsole = if pkgs.stdenv.hostPlatform.isx86_64 then "ttyS0" else "ttyAMA0";
in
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

  boot.kernelParams = [ "console=${serialConsole},115200" ];

  # Nobody logs in to the appliance by design. NixOS otherwise refuses a
  # configuration without a way to log in.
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

  systemd.services =
    # Rugix Ctrl runs `docker` from its PATH, which the upstream units leave
    # out. The Nexigon agent runs Rugix Ctrl for app deployments.
    lib.genAttrs [ "rugix-ctrl-daemon" "rugix-apps-recover" "nexigon-agent" ] (_: {
      path = [ config.virtualisation.docker.package ];
    })
    # The headless profile disables only the x86-64 serial console's login.
    // {
      "serial-getty@${serialConsole}".enable = false;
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
          # One release carries a bundle for each architecture.
          asset = "update-${pkgs.stdenv.hostPlatform.parsed.cpu.name}.rugixb";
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
