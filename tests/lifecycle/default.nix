# Lifecycle test of the appliance, also the base of the interactive demo.
#
# The appliance boots its real factory image through UEFI, gets its network from
# the server, and installs app and system bundles that the server hosts.
{
  lib,
  testers,
  linkFarm,
  writeShellApplication,
  openssh,
  qemu-utils,
  systemd,
  appliance,
  artifacts,
}:
let
  bundles = {
    python-web-app-v1 = "${artifacts.python-web-app-v1}/python-web-server.rugixb";
    python-web-app-v2 = "${artifacts.python-web-app-v2}/python-web-server.rugixb";
    update-v2 = "${artifacts.update-v2}/update.rugixb";
    update-v3-delta = "${artifacts.update-v3-delta}/update.rugixb";
  };
  webroot = linkFarm "webroot" (
    lib.concatLists (
      lib.mapAttrsToList (name: bundle: [
        {
          name = "${name}.rugixb";
          path = bundle;
        }
        {
          name = "${name}.rugixb-hash";
          path = "${bundle}-hash";
        }
      ]) bundles
    )
  );

  prelude = ''
    FACTORY_IMAGE = "${artifacts.image-v1}/${appliance.config.image.filePath}"
    WEBROOT = "${webroot}"
    QEMU_IMG = "${lib.getExe' qemu-utils "qemu-img"}"
  '';
  helpers = builtins.readFile ./helpers.py;
in
testers.runNixOSTest (
  { config, ... }:
  {
    name = "appliance-lifecycle";
    globalTimeout = 1800;

    nodes = {
      server = import ./server.nix { inherit webroot; };
      appliance = ./launcher.nix;
    };

    testScript = prelude + helpers + builtins.readFile ./lifecycle.py;

    interactive = {
      sshBackdoor.enable = true;
      # Pairing with Nexigon Hub needs the internet, which the QEMU user network
      # provides.
      nodes.appliance.virtualisation.qemu.options = [ "-nic user,model=virtio" ];
      # Replaces the automated test script, which the submodule inherits.
      testScript = lib.mkForce (
        prelude
        + ''
          SSH = "${lib.getExe openssh}"
          SSH_PROXY = "${systemd}/lib/systemd/systemd-ssh-proxy"
          SSH_KEY = "${./ssh-key}"
        ''
        + helpers
        + builtins.readFile ./demo.py
      );
    };

    # The interactive driver runs IPython startup files in the namespace of its
    # REPL. The demo uses one to define its helpers there.
    passthru.demo = writeShellApplication {
      name = "appliance-demo";
      text = ''
        # The driver keeps machine state in XDG_RUNTIME_DIR, usually a small
        # tmpfs, and the appliance's disk grows with every update. The path
        # becomes part of the SSH host name of the VSOCK backdoor, which SSH
        # lowercases, so it cannot come from mktemp.
        XDG_RUNTIME_DIR=/var/tmp/rugix-example-nixos-$$
        mkdir -m 0700 "$XDG_RUNTIME_DIR"
        IPYTHONDIR=$XDG_RUNTIME_DIR/ipython
        export XDG_RUNTIME_DIR IPYTHONDIR
        trap 'rm -rf "$XDG_RUNTIME_DIR"' EXIT
        mkdir -p "$IPYTHONDIR/profile_default/startup"
        echo 'exec(driver.tests)' >"$IPYTHONDIR/profile_default/startup/demo.py"
        ${config.interactive.driver}/bin/nixos-test-driver "$@"
      '';
    };
  }
)
