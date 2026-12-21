# Rugix NixOS Appliance Example

This repository builds a NixOS appliance whose operating system updates as a
whole and whose workloads update independently as container apps.
[Rugix](https://rugix.org) is an open-source tool suite for updating embedded
Linux devices. Its device component, [Rugix Ctrl](https://rugix.org/docs/ctrl),
installs both kinds of updates, and [Nexigon](https://nexigon.cloud) adds
remote access and fleet-wide rollouts. One flake builds the factory disk image,
full and delta system update bundles, and app bundles. A NixOS VM test boots
the real factory image and walks through the whole update lifecycle.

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
- The same configuration for x86-64 and AArch64. The AArch64 outputs are
  evaluated but neither built nor tested.

## Architecture

### Disk Layout

A boot group is one bootable system: a store partition and the kernel image
that boots it. The appliance has two, `a` and `b`. Its disk is a GPT disk with
four partitions, and the factory image is a raw image of this disk.

| #   | Label         | Filesystem | Contents                                                  |
| --- | ------------- | ---------- | --------------------------------------------------------- |
| 1   | `boot`        | vfat (ESP) | systemd-boot and the kernel image of each boot group      |
| 2   | `nix-store-a` | squashfs   | Read-only Nix store of boot group `a`                     |
| 3   | `nix-store-b` | squashfs   | Read-only Nix store of boot group `b`, written by updates |
| 4   | `root`        | ext4       | Writable state shared by both boot groups                 |

In the factory image, only group `a` is complete, and `nix-store-b` is empty.
The store partitions have a fixed size, 2 GiB in production, because an update
writes a new store into an existing partition. The root partition, 5 GiB in
production, holds installed apps and their data, Docker images and volumes,
Rugix state, and the device identity that the Nexigon agent receives when it
pairs. A product should grow it to the size of the disk at first boot, for
example with
[systemd-repart](https://www.freedesktop.org/software/systemd/man/latest/systemd-repart.html).
The appliance and Rugix refer to the partitions by label, never by number.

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

Selection fails closed. If the variable is missing, empty, or malformed, or if
it names another entry, the generator logs an error to the console and
generates no mount unit. The initrd then refuses to switch root and stops in
emergency mode, which the headless profile turns into a reboot. The initrd
never guesses a store, since a store from another version would not match the
kernel and initrd that booted.

### Updates, Trial Boots, and Commits

Rugix Ctrl manages the two boot groups `a` and `b`. Each group has a `system`
slot, its store partition, and a `boot` slot, its UKI on the ESP. A system
update bundle carries one payload per slot and installs into the spare group,
the group that is not running. A trial reboot boots the spare group once,
through the one-shot entry of systemd-boot. Committing makes the running group
the default. Until then, the next reboot returns to the default group, so a
version that does not work is one reboot away from the previous one.

The factory image contains only the UKI of group `a`, and its `loader.conf`
makes `nixos-a.efi` the default until Rugix records another one. Bundles
never update systemd-boot or `loader.conf`.

Each bundle declares its version and the product that it is built for. The
version is `system.image.version`, which the running system reports as
`IMAGE_VERSION` in `/etc/os-release`. The product combines the system ID and
the architecture, such as `appliance-x86_64`. Rugix Ctrl refuses system
bundles for another product, so a bundle never installs on another variant
of the appliance or on another architecture.

Bundle payloads are split into content-defined chunks and deduplicated. The
delta bundle from version 2 to version 3 instead carries binary patches
against the version 2 payloads, so it installs only on an appliance that runs
version 2 of the same architecture. To install it, Rugix looks for a slot whose
recorded payload hash matches version 2 and patches from that slot. Rugix
records payload hashes only for immutable slots, so all four slots are
immutable.

### Persistent Data

Both boot groups share the root partition, so apps, app data, Docker data,
and the device identity survive app updates, app rollbacks, system updates,
and fallbacks. A system fallback switches the store and the kernel but not the
data. If a new version migrates state, for example a database schema, the
previous version must still work with the migrated state after a fallback. For
the same reason `system.stateVersion` stays at `26.11` across all versions:
NixOS modules use it to keep the format of persistent state stable.

`/etc` is an overlay of the version's files with a writable layer on the root
partition. It keeps the machine ID, from which the Nexigon agent derives the
device's fingerprint, and the agent's TLS key in `/etc/nexigon/agent/ssl`.
A file changed on the device hides the same file of every later version, so
configure the appliance through NixOS instead.

### Container Apps

Rugix Apps installs container workloads from app bundles. Each installation
creates a new generation of the app, and a rollback activates the previous
generation. All generations of an app share one persistent data directory. The
example app [`python-web-server`](apps/python-web-server) shows its version and
how often it has started, which makes generation switches visible.

## Run the Demo

The demo needs x86-64 Linux with KVM and Nix with flakes enabled. Its AArch64
variant is evaluated but neither built nor tested.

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
forward_ports()
appliance_shell()
```

`boot_groups()` returns the active and the default boot group. `forward_ports()`
makes Rugix Admin and the app, which listen only on the appliance's loopback
interface, available at `http://127.0.0.1:7492/` and `http://127.0.0.1:8080/`
on your machine. `appliance_shell()` opens a root shell on the appliance.

The demo keeps the disks of both machines in `/var/tmp` and removes them when
it exits. The appliance's disk grows to a few GiB as it installs system
updates.

## Manage the Appliance With Nexigon

This walkthrough pairs a fresh demo appliance with Nexigon Hub, updates its
system and app from Nexigon, and opens its web interfaces remotely. It needs a
[Nexigon Cloud account](https://eu.nexigon.cloud/signup) and, for publishing
releases, [Nexigon CLI](https://docs.nexigon.dev/cli/installation) with an
organization API token, and `jq`. In the demo, the appliance reaches the
internet through QEMU's user network, which the automated test leaves out.

If you followed the session above, exit the demo and run it again, so that
the appliance runs the factory image. Then call only `start()`.

### Pair the Appliance

In Nexigon Hub, open **Devices**, choose **Add Device**, and copy the token
from the command in the **Provisioning Token** tab. The token has the form
`eu.nexigon.cloud,PAIRING_KEY`. Then run:

```python
provision_nexigon()
```

The function reads the token without echoing it and passes it to the
provisioning endpoint of the Nexigon agent on the appliance. The token never
reaches a file or the shell history. The function then checks that the agent
stored its credentials and returns the device ID and the Hub URL.

A paired agent changes how trial boots end. The agent checks for updates as
soon as it connects to Nexigon Hub, and every check commits a trial boot,
including one that you start with `reboot(spare=True)`. An unpaired appliance
stays on trial until you call `commit_system()`, so the next reboot falls
back. A paired appliance falls back only if its trial boot never reaches
Nexigon Hub and then reboots. The example has no watchdog that triggers this
reboot; a product should add one.

### Publish Releases

> [!WARNING]
> The demo's system bundles contain the public test SSH key, which grants
> root access. Never install them on real devices.

The demo appliance runs the test configuration, whose system ID is
`appliance-demo` instead of `appliance`. The agent installs the bundle that is
named for the appliance's product, here `appliance-demo-x86_64.rugixb`.
By default, production appliances never request a demo bundle, and they
refuse one even if it is selected explicitly. In a clone of this repository, build the bundles of the test
configuration:

```shell
for artifact in update-v2 update-v3-delta python-web-app-v1; do
  nix build --out-link "$artifact" ".#checks.x86_64-linux.lifecycle.artifacts.$artifact"
done
```

For an AArch64 appliance, build the `aarch64-linux` artifacts and replace
`x86_64` with `aarch64` in the asset names below.

The following commands publish the releases in a new repository `my-repo`.
Each bundle becomes an asset of a version, with the hash that the agent passes
to Rugix Ctrl in its `rugix.bundleHash` metadata:

```shell
attach() {
  local version=$1 bundle=$2 name=$3 asset hash
  asset=$(nexigon-cli repositories assets upload my-repo "$bundle" | jq -r .assetId)
  hash=$(cat "$bundle-hash")
  nexigon-cli repositories versions assets add "$version" "$asset" "$name" \
    --metadata "{\"rugix\": {\"bundleHash\": \"$hash\"}}"
}

nexigon-cli repositories create "My Repository" --path-name my-repo
```

A system release is a version of a package with the metadata `imageVersion`
and a locked tag, both equal to the version of the image. Version 1 has no
bundle. It lets the agent recognize the factory image. Version 3 carries the
delta, which patches the version 2 payloads, so it names version 2 as its
base. A device on another version then installs version 2 first.

```shell
nexigon-cli repositories packages create my-repo appliance-demo
nexigon-cli repositories versions create my-repo/appliance-demo \
  --tag 1,locked --metadata '{"imageVersion": "1"}'
nexigon-cli repositories versions create my-repo/appliance-demo \
  --tag 2,locked --metadata '{"imageVersion": "2"}'
nexigon-cli repositories versions create my-repo/appliance-demo \
  --tag 3,locked --metadata '{"imageVersion": "3"}' --base my-repo/appliance-demo/2
attach my-repo/appliance-demo/2 update-v2/update.rugixb appliance-demo-x86_64.rugixb
attach my-repo/appliance-demo/3 update-v3-delta/update.rugixb appliance-demo-x86_64.rugixb
```

To let devices skip version 2, publish the full bundle of version 3,
`.#checks.x86_64-linux.lifecycle.artifacts.update-v3`, as version 3 without a
base instead. The public `.#update-v3` is the production bundle, whose store
payload does not fit the demo's smaller store partitions.

An app release is a version of a package of kind `rugix-app`, with a bundle
named for the app and the architecture:

```shell
nexigon-cli repositories packages create my-repo python-web-server --kind rugix-app
nexigon-cli repositories versions create my-repo/python-web-server --tag 1.0.0,locked
attach my-repo/python-web-server/1.0.0 python-web-app-v1/python-web-server.rugixb \
  python-web-server-x86_64.rugixb
```

### Deploy the Releases

In Nexigon Hub, link `my-repo` to the device's project under **Project
Settings → Linked Repositories**. Then, on the device's page:

1. Choose **Configure Updates**, select the `appliance-demo` package, and pin
   version 3. The appliance installs version 2, reboots into it on trial, and
   commits it once the agent reconnects. Then it installs version 3 likewise.
2. On the **Applications** tab, choose **Add Application**, select the
   `python-web-server` package, and pin version 1.0.0.

To roll out a release to a fleet, let the devices follow a tag, such as
`stable`, and move the tag from one version to the next.

### Open Rugix Admin and the App Remotely

The agent exports the app as `python-web-server`. Once the app runs, open it
with the **python-web-server** button on the device's page in Nexigon Hub.

Rugix Admin refuses requests for the host names of Nexigon Hub's URLs. It
accepts only `localhost`, IP addresses, and the host names in its
`allowed-hosts` setting. The agent therefore does not export it, but allows
forwarding its port. Forward the port to your machine, with the device ID from
the device's page:

```shell
nexigon-cli forward DEVICE_ID 7492:7492
```

Then open <http://localhost:7492>. The
[Nexigon documentation](https://docs.nexigon.dev) describes releases,
deployments, and remote access in detail.

## Run the Checks

```console
nix flake check -L
```

The checks are defined for x86-64 and AArch64 Linux, and `lifecycle` also
needs KVM. CI runs them only on x86-64, so the AArch64 outputs are evaluated
but neither built nor tested. The checks use the test configuration, so CI
also builds the production image and bundles.

- `formatting` runs the formatters and linters of `nix fmt`.
- `slot-selection` runs the initrd generator against synthetic EFI variables:
  valid entries select the right partition. Missing, empty, unterminated, and
  truncated values, values with data after the terminator, and unknown
  entries mount nothing.
- `lifecycle` boots the factory image through UEFI without test
  instrumentation. Without a default route, it installs, updates, and rolls
  back the app, the rollbacks through the Rugix Ctrl daemon as Rugix Admin
  does. It checks the version and product of the system bundles and that the
  demo appliance refuses a bundle of the production appliance. It then
  installs a full system update, falls back from an uncommitted
  trial boot, commits a second trial boot, and installs and commits the delta
  update. Finally, it boots an unknown entry, which stops in the initrd and
  reboots into the default group. Every installation verifies the bundle hash.
  The test also checks that Rugix Admin and the app listen only on the
  loopback interface and that the machine ID survives all updates. The test
  script takes four to five minutes.
- `demo` builds the interactive demo.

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
the delta bundle carries a patch of it. Each hash file contains the hash to
pass to `rugix-ctrl update install --bundle-hash` or
`rugix-ctrl apps install --bundle-hash`. To publish a system bundle in Nexigon
Hub, attach it to a version of the package `appliance` as
`appliance-x86_64.rugixb` or `appliance-aarch64.rugixb`, as described for the
demo in [Publish Releases](#publish-releases).

Unsuffixed packages target the architecture of the build machine. Each package
in the table also exists with an `-x86_64` and an `-aarch64` suffix, such as
`image-v1-aarch64`. The Rugix, Rugix Admin, and Nexigon flakes build their
packages natively for each platform, so building for the other architecture
needs a native or remote builder of that architecture. On an Apple silicon Mac,
the outputs are those of `aarch64-linux` and need a Linux builder, for example
the `nix.linux-builder` of nix-darwin.

The product of a system bundle includes the architecture, so Rugix Ctrl
refuses a bundle built for another architecture.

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
[`appliance/releases.nix`](appliance/releases.nix) does. A variant with
another `system.image.id`, such as the test configuration, is another
product, so its bundles and those of the production configuration do not
install on each other's devices. The A/B layout has three options:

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
  accepts it. The demo's system bundles contain it, so never install them on
  real devices. In Nexigon Hub, they have asset names that production
  appliances do not request by default. They are built for another product,
  so production appliances refuse them even if selected explicitly.
- Until the appliance is paired, the Nexigon provisioning endpoint listens on
  port 6947 of all IPv4 interfaces, and the firewall lets it through. Anyone
  who reaches it first can pair the appliance with their own Hub. A product
  should restrict the port, for example to a service interface, or provision
  in the factory.
- Every installation verifies the bundle against its build-time hash: the test
  passes it to Rugix Ctrl, and so does the Nexigon agent from the bundle's
  metadata. Without a hash, Rugix Ctrl refuses the unsigned bundles. The hash
  proves integrity only if it reaches the device through a trusted channel.
  The bundles are not signed; a product that distributes bundles another way
  should sign them.
- The appliance does not use Secure Boot, and its UKIs are not signed. Anyone
  with physical access can boot another system. systemd-boot's editor is
  disabled, so the kernel command line cannot change at boot. A product should
  enable Secure Boot with signed UKIs and a signed systemd-boot.
- The example app uses Python's development-grade `http.server` and publishes
  its port only on the loopback interface.
- Rugix Admin listens only on the loopback interface. Remote access goes
  through port forwarding with Nexigon.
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
