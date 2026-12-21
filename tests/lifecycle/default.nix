# Boots the factory image through UEFI and walks it through app and system
# updates, rollbacks, and fallbacks.
{
  lib,
  testers,
  linkFarm,
  writeShellApplication,
  writeText,
  openssh,
  qemu-utils,
  systemd,
  mkBundle,
  appliance,
  productionProduct,
  artifacts,
}:
let
  # A bundle for the production appliance, which the demo appliance must refuse.
  production-product = mkBundle {
    name = "update";
    version = "2";
    manifest = {
      update-type = "full";
      products = [ productionProduct ];
      payloads = [
        {
          filename = "boot";
          delivery = {
            type = "slot";
            slot = "boot";
          };
          block-encoding = {
            chunker = "casync-64";
            deduplicate = true;
          };
        }
      ];
    };
    payloads.boot = writeText "boot" "Not a UKI\n";
  };

  bundles = {
    production-product = "${production-product}/update.rugixb";
    python-web-app-v1 = "${artifacts.python-web-app-v1}/python-web-server.rugixb";
    python-web-app-v2 = "${artifacts.python-web-app-v2}/python-web-server.rugixb";
    update-v2 = "${artifacts.update-v2}/update.rugixb";
    update-v3-delta = "${artifacts.update-v3-delta}/update.rugixb";
  };
  webroot = linkFarm "webroot" (
    lib.concatMapAttrs (name: bundle: {
      "${name}.rugixb" = bundle;
      "${name}.rugixb-hash" = "${bundle}-hash";
    }) bundles
  );

  # The part of the script that the automated test and the demo share.
  helpers = ''
    FACTORY_IMAGE = "${artifacts.image-v1}/${artifacts.image-v1.filePath}"
    WEBROOT = "${webroot}"
    QEMU_IMG = "${lib.getExe' qemu-utils "qemu-img"}"
    PRODUCT = "${appliance.config.services.rugix.ctrlSettings.product}"
  ''
  + builtins.readFile ./helpers.py;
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

    testScript = helpers + builtins.readFile ./lifecycle.py;

    interactive = {
      sshBackdoor.enable = true;
      # Internet access for pairing with Nexigon Hub.
      nodes.appliance.virtualisation.qemu.options = [ "-nic user,model=virtio" ];
      # Replaces the automated test script, which the submodule inherits.
      testScript = lib.mkForce (
        helpers
        + ''
          SSH = "${lib.getExe openssh}"
          SSH_PROXY = "${systemd}/lib/systemd/systemd-ssh-proxy"
          SSH_KEY = "${./ssh-key}"
          NEXIGON_DATA_PATH = "${appliance.config.services.nexigon-agent.dataPath}"
        ''
        + builtins.readFile ./demo.py
      );
    };

    # The demo appliance installs these bundles, also from Nexigon Hub.
    passthru.artifacts = artifacts;

    # The interactive driver runs IPython startup files in the namespace of its
    # REPL.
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
