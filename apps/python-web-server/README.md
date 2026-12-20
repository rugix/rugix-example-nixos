# Python Web Server

A Rugix app that serves a status page with its version and how often it has
started. The start count lives in the app's persistent data directory, so it
keeps growing across app updates, app rollbacks, and system updates.

> [!CAUTION]
> The server uses Python's `http.server`, which is not meant for production.
> The app publishes its port only on the loopback interface of the device.

## Endpoints

| Path      | Response                                             |
| --------- | ---------------------------------------------------- |
| `/`       | HTML page with the version and the start count       |
| `/status` | JSON such as `{"version": "1.0.0", "startCount": 3}` |

## Build the Bundle

[`default.nix`](default.nix) builds the container image with `dockerTools` and
packages it with `rugix.lib.mkComposeBundle` into `python-web-server.rugixb`
and its hash file. The bundle contains the image, so the device needs no
registry access. To use the app in another flake, copy this directory and call
it with the package set of the device and a version:

```nix
pkgsTarget.callPackage ./apps/python-web-server {
  mkComposeBundle = rugix.lib.mkComposeBundle { pkgs = pkgsBuild; };
  version = "1.0.0";
}
```

`pkgsBuild` is the package set of the build machine. The bundle declares that
it needs Docker Compose 2.20 or later and claims TCP port 8080.

## Hardening

The container runs read-only without privileges beyond `SETUID` and `SETGID`.
The server needs them to drop from root to `nobody` after it has counted the
start. It cannot gain new privileges and has only a small `/tmp` in memory.
