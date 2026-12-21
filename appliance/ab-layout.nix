# The UKI does not depend on the boot group it is installed into. The initrd
# mounts the store partition that belongs to the boot entry systemd-boot
# selected; see store-slot-generator.sh.
{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:
let
  cfg = config.appliance.layout;
  inherit (pkgs.stdenv.hostPlatform) efiArch;

  uki = "${config.system.build.uki}/${config.system.boot.loader.ukiFile}";

  storeSlotGenerator = pkgs.writeShellApplication {
    name = "store-slot-generator";
    runtimeInputs = [ pkgs.coreutils ];
    text = builtins.readFile ./store-slot-generator.sh;
  };

  fixedSize = size: {
    SizeMinBytes = size;
    SizeMaxBytes = size;
  };
in
{
  imports = [ "${modulesPath}/image/repart.nix" ];

  options.appliance.layout = {
    storeSlotSize = lib.mkOption {
      type = lib.types.str;
      default = "2G";
      description = ''
        Size of each Nix store partition, in systemd-repart syntax. Updates
        cannot resize partitions, so this bounds every future system closure.
      '';
    };

    rootSize = lib.mkOption {
      type = lib.types.str;
      default = "5G";
      description = "Size of the persistent root partition, in systemd-repart syntax.";
    };

    bootMenuTimeout = lib.mkOption {
      type = lib.types.ints.unsigned;
      default = 3;
      description = ''
        Seconds systemd-boot shows its menu before booting the default entry.
        With 0, systemd-boot boots right away unless a key is pressed.
      '';
    };
  };

  config = {
    # Partitions appear in the order of their names.
    image.repart = {
      enable = true;
      split = true;
      partitions = {
        "1-boot" = {
          contents = {
            "/EFI/BOOT/BOOT${lib.toUpper efiArch}.EFI".source =
              "${config.systemd.package}/lib/systemd/boot/efi/systemd-boot${efiArch}.efi";
            "/EFI/Linux/nixos-a.efi".source = uki;
            # The factory image boots group a until Rugix commits another default.
            # Without the editor, nobody can change the kernel command line at boot.
            "/loader/loader.conf".source = pkgs.writeText "loader.conf" ''
              timeout ${toString cfg.bootMenuTimeout}
              default nixos-a.efi
              editor no
            '';
          };
          repartConfig = {
            Type = "esp";
            Label = "boot";
            Format = "vfat";
            SplitName = "-";
          }
          // fixedSize "256M";
        };
        "2-nix-store-a" = {
          storePaths = [ config.system.build.toplevel ];
          nixStorePrefix = "/";
          repartConfig = {
            Type = "linux-generic";
            Label = "nix-store-a";
            Format = "squashfs";
            SplitName = "nix-store";
          }
          // fixedSize cfg.storeSlotSize;
        };
        "3-nix-store-b" = {
          repartConfig = {
            Type = "linux-generic";
            Label = "nix-store-b";
            SplitName = "-";
          }
          // fixedSize cfg.storeSlotSize;
        };
        "4-root" = {
          repartConfig = {
            Type = "linux-generic";
            Label = "root";
            Format = "ext4";
            SplitName = "-";
          }
          // fixedSize cfg.rootSize;
        };
      };
    };

    # Keyed by the boot group slot that each payload is installed into.
    system.build.updatePayloads = {
      system = "${config.system.build.image}/${config.image.baseName}.nix-store.raw";
      boot = uki;
    };

    fileSystems = {
      "/" = {
        device = "/dev/disk/by-partlabel/root";
        fsType = "ext4";
      };
      "/boot" = {
        device = "/dev/disk/by-partlabel/boot";
        fsType = "vfat";
        options = [ "umask=0077" ];
      };
    };

    boot.loader.grub.enable = false;
    boot.initrd = {
      availableKernelModules = [ "squashfs" ];
      systemd = {
        contents."/etc/systemd/system-generators/store-slot-generator".source =
          lib.getExe storeSlotGenerator;
        # Without a store selected by the generator, the unit does not exist and
        # the initrd stops in emergency mode.
        targets.initrd-fs.requires = [ "sysroot-nix-store.mount" ];
      };
    };

    services.rugix.settings = {
      config-partition.disabled = true;
      data-partition.disabled = true;
      boot-flow = {
        type = "systemd-boot";
        entries = {
          a = "nixos-a.efi";
          b = "nixos-b.efi";
        };
      };
      # Delta updates need recorded payload hashes, which Rugix keeps only for
      # immutable slots.
      slots = {
        system-a = {
          type = "block";
          device = "/dev/disk/by-partlabel/nix-store-a";
          immutable = true;
        };
        system-b = {
          type = "block";
          device = "/dev/disk/by-partlabel/nix-store-b";
          immutable = true;
        };
        boot-a = {
          type = "file";
          path = "/boot/EFI/Linux/nixos-a.efi";
          immutable = true;
        };
        boot-b = {
          type = "file";
          path = "/boot/EFI/Linux/nixos-b.efi";
          immutable = true;
        };
      };
      boot-groups = {
        a.slots = {
          system = "system-a";
          boot = "boot-a";
        };
        b.slots = {
          system = "system-b";
          boot = "boot-b";
        };
      };
    };
  };
}
