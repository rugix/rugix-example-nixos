# Rugix NixOS Appliance Example

This repository builds a NixOS appliance whose operating system updates as a
whole and whose workloads update independently as container apps.
[Rugix Ctrl](https://rugix.org/docs/ctrl) installs both kinds of updates on the
device, and [Nexigon](https://nexigon.cloud) adds remote access and fleet-wide
rollouts. One flake builds the factory disk image, full and delta system update
bundles, and app bundles. A NixOS VM test boots the real factory image and
walks through the whole update lifecycle.

> [!CAUTION]
> This is an example, not a hardened product. Read the
> [security notes](#security-notes) before you build on it.

## What It Demonstrates

- Atomic A/B system updates with trial boots, automatic fallback, and
  explicit commits, built on a UEFI disk image with two read-only Nix store
  partitions and one persistent root partition.
- Store selection in the initrd that fails closed: the kernel image does not
  depend on the boot group, and the initrd mounts the store that belongs to the
  boot entry systemd-boot selected.
- Full and delta system update bundles.
- A container app built with `dockerTools` and packaged as a Rugix app, which
  updates and rolls back without losing its data.
- [Rugix Admin](https://github.com/rugix/rugix-admin), a local web interface
  for Rugix Ctrl.
- Pairing with Nexigon, then fleet-wide system and app updates and remote
  access to Rugix Admin and the app through Nexigon.
- The same configuration for x86-64 and AArch64.

## Architecture

### Disk Layout

The appliance disk is a GPT disk with four partitions. The factory image is a
raw image of this disk.

| #   | Label         | Filesystem | Contents                                                  |
| --- | ------------- | ---------- | --------------------------------------------------------- |
| 1   | `boot`        | vfat (ESP) | systemd-boot and the kernel image of each boot group      |
| 2   | `nix-store-a` | squashfs   | Read-only Nix store of boot group `a`                     |
| 3   | `nix-store-b` | squashfs   | Read-only Nix store of boot group `b`, written by updates |
| 4   | `root`        | ext4       | Writable state shared by both boot groups                 |

A boot group is one bootable system: a store partition and the kernel image
that boots it. In the factory image, only group `a` is complete, and
`nix-store-b` is empty. The store partitions have a fixed size, 2 GiB in
production, because an update writes a new store into an existing partition.
The root partition, 5 GiB in production, holds installed apps and their data,
Docker images and volumes, Rugix state, and the device identity that the
Nexigon agent receives when it pairs. `/` and `/boot` mount by partition label.

The image layout follows the approach of Applicative Systems'
[Nixcademy series on NixOS appliance images](https://nixcademy.com/posts/immutable-ab-system-partitions-with-nixos-for-ota-updates-with-systemd-sysupdate/).

### Store Selection in the Initrd

A unified kernel image (UKI) bundles the kernel, the initrd, and the kernel
command line into one EFI binary. The ESP holds the UKI of group `a` at
`/EFI/Linux/nixos-a.efi` and that of group `b` at `/EFI/Linux/nixos-b.efi`.
An update installs the UKI of a version into either path unchanged, so its
command line cannot name a store partition. Instead, systemd-boot records the
entry it booted in the `LoaderEntrySelected` EFI variable. A systemd generator
in the initrd reads the variable and generates a mount unit, which mounts
`nix-store-a` for `nixos-a.efi` or `nix-store-b` for `nixos-b.efi` read-only at
`/nix/store` of the new root. The initrd file systems require that unit.

Selection fails closed. If the variable is missing, empty, or names another
entry, the generator logs an error to the console and generates no mount unit.
The initrd then refuses to switch root and stops in emergency mode, which the
headless profile turns into a reboot. The initrd never guesses a store, since a
store from another version would not match the kernel and initrd that booted.

### Updates, Trial Boots, and Commits

Rugix Ctrl manages the two boot groups `a` and `b`. Each group has a `system`
slot, its store partition, and a `boot` slot, its UKI on the ESP. A system
update bundle carries one payload per slot and installs into the spare group,
the group that is not running. A trial reboot boots the spare group once,
through the one-shot entry of systemd-boot. Committing makes the running group
the default. Until then, the next reboot returns to the default group, so a
version that does not work is one reboot away from the previous one.

The factory image contains only the UKI of group `a`, and its `loader.conf`
makes `nixos-a.efi` the default until Rugix records another one. The bundle
version is `system.image.version`, which the running system reports as
`IMAGE_VERSION` in `/etc/os-release`.

Bundle payloads are split into content-defined chunks and deduplicated. The
delta bundle from version 2 to version 3 instead carries binary patches
against the version 2 payloads. To install it, Rugix looks for a slot whose
recorded payload hash matches version 2 and patches from that slot. Rugix
records payload hashes only for immutable slots, so all four slots are
immutable.

### Persistent Data

Both boot groups share the root partition, so apps, app data, Docker data,
and the device identity survive app updates, app rollbacks, system updates,
and fallbacks. A system fallback switches the store and the kernel but not the
data. If a new version migrates state, for example a database schema, the
previous version must still work with the migrated state after a fallback. For
the same reason `system.stateVersion` stays at `26.05` across all versions:
NixOS modules use it to keep the format of persistent state stable.

### Container Apps

Rugix Apps installs container workloads from app bundles. Each installation
creates a new generation of the app, and a rollback activates the previous
generation. All generations of an app share one persistent data directory. The
example app [`python-web-server`](apps/python-web-server) shows its version and
how often it has started, which makes generation switches visible.

## Run the Demo

The demo needs x86-64 or AArch64 Linux with KVM and Nix with flakes enabled.

```console
nix run github:rugix/rugix-example-nixos
```

This opens a Python shell of the NixOS test driver with two virtual machines.
`server` provides DHCP, DNS, and the bundles over HTTP. `appliance` boots the
factory image of the test configuration, which adds an SSH key and smaller
store partitions to the production configuration. The shell lists its helper
functions on start. A session could look like this:

```python
start()
install_app("python-web-app-v1")
app_status()
install_system_update("update-v2")
reboot(spare=True)
boot_groups()
commit_system()
appliance_shell()
```

`boot_groups()` returns the active and the default boot group, and
`appliance_shell()` opens a root shell on the appliance.

The demo keeps the disks of both machines in `/var/tmp` and removes them when
it exits. The appliance's disk grows to a few GiB as it installs system
updates.

### Pair the Appliance With Nexigon

Create a pairing key in Nexigon Hub, then run:

```python
provision_nexigon()
```

The function reads the key without echoing it and passes it to the
provisioning endpoint of the Nexigon agent on the appliance. The key never
reaches a file or the shell history. The function then checks that the agent
stored its credentials and returns the device ID and the Hub URL. In the demo,
the appliance reaches the internet through QEMU's user network, which the
automated test leaves out.

Once the appliance is paired, the agent installs the system and app releases
that you deploy in Nexigon Hub through Rugix Ctrl. It looks for system bundles
named `update.rugixb` and passes the hash in the `rugix.bundleHash` metadata of
a bundle to Rugix Ctrl, so add the content of the `.rugixb-hash` file there
when you upload a bundle. Without the hash, Rugix Ctrl requires a signature and
refuses these unsigned bundles. The
[Nexigon documentation](https://docs.nexigon.dev) describes releases and
deployments. Remote access exports Rugix Admin as `rugix-admin` and the example
app as `python-web-server`.

## Run the Checks

```console
nix flake check -L
```

The checks run on x86-64 and AArch64 Linux. `lifecycle` also needs KVM.

- `formatting` runs the formatters and linters of `nix fmt`.
- `slot-selection` runs the initrd generator against synthetic EFI variables:
  valid entries select the right partition, and missing, empty, and unknown
  entries mount nothing.
- `lifecycle` boots the factory image through UEFI without test
  instrumentation. Without a default route, it installs, updates, and rolls
  back the app. It then installs a full system update, falls back from an
  uncommitted trial boot, commits a second trial boot, and finally installs
  and commits the delta update. Every installation verifies the bundle hash.
  The test script takes four to five minutes.

To evaluate the outputs of all platforms without building them, run:

```console
nix flake check --all-systems --no-build
```

## Build the Artifacts

```console
nix build .#image-v1 .#update-v3-delta .#python-web-app-v1
```

| Output              | Contents                                 | Files                                                       |
| ------------------- | ---------------------------------------- | ----------------------------------------------------------- |
| `image-v1`          | Factory disk image, version 1            | `appliance_1.raw`, `appliance_1.nix-store.raw`              |
| `update-v2`         | Full system bundle, version 2            | `update.rugixb`, `update.rugixb-hash`                       |
| `update-v3`         | Full system bundle, version 3            | `update.rugixb`, `update.rugixb-hash`                       |
| `update-v3-delta`   | Delta bundle from version 2 to version 3 | `update.rugixb`, `update.rugixb-hash`                       |
| `python-web-app-v1` | App bundle, version 1.0.0                | `python-web-server.rugixb`, `python-web-server.rugixb-hash` |
| `python-web-app-v2` | App bundle, version 2.0.0                | `python-web-server.rugixb`, `python-web-server.rugixb-hash` |

`appliance_1.nix-store.raw` is the store partition of version 1 on its own.
The full bundles carry this file of their version as the `system` payload, and
the delta bundle carries a patch of it. Each hash file contains the hash to pass to
`rugix-ctrl update install --bundle-hash` or `rugix-ctrl apps install
--bundle-hash`.

Unsuffixed packages target the architecture of the build machine. Each package
in the table also exists with an `-x86_64` and an `-aarch64` suffix, such as
`image-v1-aarch64`. The Rugix, Rugix Admin, and Nexigon flakes build their
packages natively for each platform, so building for the other architecture
needs a native or remote builder of that architecture. On an Apple silicon Mac,
the outputs are those of `aarch64-linux` and need a Linux builder, for example
the `nix.linux-builder` of nix-darwin.

## Customize the Appliance

`nixosConfigurations.appliance` is the production configuration. To try a
change, extend it in your own flake, for example with an SSH key for root:

```nix
{
  inputs.rugix-example-nixos.url = "github:rugix/rugix-example-nixos";

  outputs =
    { rugix-example-nixos, ... }:
    {
      nixosConfigurations.appliance = rugix-example-nixos.nixosConfigurations.appliance.extendModules {
        modules = [
          {
            services.openssh.enable = true;
            users.users.root.openssh.authorizedKeys.keys = [ "ssh-ed25519 AAAA... you@example.com" ];
          }
        ];
      };
    };
}
```

Then build its image with
`nix build .#nixosConfigurations.appliance.config.system.build.image`.

For a product, copy [`appliance`](appliance) into your flake and use the
upstream modules directly, as [`flake.nix`](flake.nix) does:
`rugix.nixosModules.rugix`, `rugix-admin.nixosModules.rugix-admin`, and
`nexigon.nixosModules.nexigon-agent`, each with the overlay of its flake.
Replace the QEMU guest profile with the configuration of your hardware, and
build bundles with `rugix.lib.mkBundle` as
[`appliance/releases.nix`](appliance/releases.nix) does. The A/B layout has
three options:

| Option                             | Default | Purpose                                                      |
| ---------------------------------- | ------- | ------------------------------------------------------------ |
| `appliance.layout.storeSlotSize`   | `"2G"`  | Size of each store partition                                 |
| `appliance.layout.rootSize`        | `"5G"`  | Size of the root partition                                   |
| `appliance.layout.bootMenuTimeout` | `3`     | Seconds systemd-boot shows its menu, `0` skips it by default |

## Code Map

| Path                                | Purpose                                                    |
| ----------------------------------- | ---------------------------------------------------------- |
| `flake.nix`                         | Inputs, platforms, and outputs                             |
| `appliance/default.nix`             | Production configuration                                   |
| `appliance/ab-layout.nix`           | Disk layout, store selection, and Rugix slots              |
| `appliance/store-slot-generator.sh` | Initrd generator that mounts the store of the booted entry |
| `appliance/releases.nix`            | Factory image and system update bundles                    |
| `apps/python-web-server`            | Example app                                                |
| `tests/slot-selection.*`            | Check of the generator with synthetic EFI variables        |
| `tests/lifecycle`                   | Lifecycle VM test and interactive demo                     |
| `treefmt.nix`                       | Formatters and linters                                     |

## Security Notes

- The production image has no SSH server and no way to log in. The SSH key in
  [`tests/lifecycle`](tests/lifecycle) is public and only the test image
  accepts it.
- Until the appliance is paired, the Nexigon provisioning endpoint listens on
  port 6947 of all IPv4 interfaces, and the firewall lets it through. Anyone
  who reaches it first can pair the appliance with their own Hub. A product
  should restrict the port, for example to a service interface, or provision
  in the factory.
- Every installation verifies the bundle against its build-time hash: the test
  passes it to Rugix Ctrl, and so does the Nexigon agent from the bundle's
  metadata. Without a hash, Rugix Ctrl refuses the unsigned bundles. The hash proves integrity only if it reaches the
  device through a trusted channel. The bundles are not signed; a product that
  distributes bundles another way should sign them.
- The example app uses Python's development-grade `http.server` and publishes
  its port only on the loopback interface.
- Rugix Admin listens only on the loopback interface. Remote access goes
  through Nexigon.
- The Rugix Ctrl daemon offers only system commit, system reboot, and app
  lifecycle operations. Factory reset stays disabled.
- The Nexigon agent settings are world-readable in the Nix store. They contain
  no tokens; the agent keeps its credentials in `/var/lib/nexigon/agent` on the
  root partition.

## Commercial Support

Rugix and Nexigon are developed by [Silitics](https://silitics.com). For
commercial support, contact [hello@silitics.com](mailto:hello@silitics.com).

## References

- [Rugix Ctrl documentation](https://rugix.org/docs/ctrl)
- [Nexigon documentation](https://docs.nexigon.dev)
- [systemd-repart](https://www.freedesktop.org/software/systemd/man/latest/systemd-repart.html)
- [systemd-boot](https://www.freedesktop.org/software/systemd/man/latest/systemd-boot.html)

## Licensing

This repository is licensed under either [MIT](LICENSE-MIT) or
[Apache 2.0](LICENSE-APACHE) at your option.
