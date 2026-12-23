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
  system.stateVersion = "26.11";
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
    # Rugix Ctrl refuses system bundles that do not list this product, such as
    # those of the demo or of another architecture. The releases and the
    # Nexigon asset name take the product from here.
    ctrlSettings.product = "${config.system.image.id}-${pkgs.stdenv.hostPlatform.parsed.cpu.name}";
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
          # A release carries a bundle for each product, such as
          # `appliance-x86_64.rugixb`.
          asset = "${config.services.rugix.ctrlSettings.product}.rugixb";
          use-bundle-hash = true;
        };
        apps = {
          enabled = true;
          use-bundle-hash = true;
        };
      };
      # Rugix Admin refuses requests for the host names of Nexigon Hub's URLs,
      # so users reach it with `nexigon-cli forward` instead of an export.
      forwarding = {
        enabled = true;
        allowed-tcp-ports = [ config.services.rugix-admin.port ];
      };
      exports = [
        {
          protocol = "http";
          id = "python-web-server";
          title = "Python Web Server";
          port = 8080;
        }
      ];
    };
  };
}
