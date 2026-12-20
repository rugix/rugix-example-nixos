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
  # Other variants of the system, such as the test configuration, override the
  # ID, and the releases override the version.
  system.image = {
    id = lib.mkDefault "appliance";
    version = lib.mkDefault "1";
  };
  networking.hostName = "appliance";

  boot.kernelParams = [ "console=${serialConsole},115200" ];
  # The headless profile disables only the x86-64 serial console's login.
  systemd.services."serial-getty@${serialConsole}".enable = false;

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

  # Rugix Ctrl runs `docker` from its PATH for Docker Compose apps, also when
  # the Nexigon agent runs it. The upstream modules of Rugix and the agent leave
  # Docker out of their units; remove this once they add it themselves.
  systemd.services = {
    rugix-ctrl-daemon.path = [ config.virtualisation.docker.package ];
    rugix-apps-recover.path = [ config.virtualisation.docker.package ];
    nexigon-agent.path = [ config.virtualisation.docker.package ];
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
          # A release carries a bundle for each system variant and
          # architecture, such as `appliance-x86_64.rugixb`.
          asset = "${config.system.image.id}-${pkgs.stdenv.hostPlatform.parsed.cpu.name}.rugixb";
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
