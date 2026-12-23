# The bundles are built with the build machine's package set, while the
# payloads come from the appliance configuration for the target platform.
{
  lib,
  runCommand,
  mkBundle,
  rugix-bundler,
  appliance,
}:
let
  withVersion =
    version: appliance.extendModules { modules = [ { system.image.version = version; } ]; };

  mkUpdate =
    configuration:
    let
      inherit (configuration.config) system services;
      inherit (system.build) updatePayloads;
    in
    mkBundle {
      name = "update";
      # Also written into the bundle, for minimum-version checks on devices.
      inherit (system.image) version;
      manifest = {
        update-type = "full";
        products = [ services.rugix.ctrlSettings.product ];
        payloads = lib.mapAttrsToList (slot: _: {
          filename = slot;
          delivery = {
            type = "slot";
            inherit slot;
          };
          block-encoding = {
            chunker = "casync-64";
            deduplicate = true;
          };
        }) updatePayloads;
      };
      payloads = updatePayloads;
    };

  factory = withVersion "1";
  update-v2 = mkUpdate (withVersion "2");
  update-v3 = mkUpdate (withVersion "3");
in
{
  # The tests boot the image file at `filePath`.
  image-v1 = factory.config.system.build.image.overrideAttrs (previous: {
    passthru = previous.passthru // {
      inherit (factory.config.image) filePath;
    };
  });
  inherit update-v2 update-v3;
  # The delta applies only on top of version 2. Without explicit slots, the
  # bundler would diff the new boot payload against the old system payload.
  update-v3-delta = runCommand "update-2-3-delta" { nativeBuildInputs = [ rugix-bundler ]; } ''
    mkdir "$out"
    rugix-bundler delta --slot system --slot boot \
      ${update-v2}/update.rugixb ${update-v3}/update.rugixb "$out/update.rugixb"
    rugix-bundler hash "$out/update.rugixb" > "$out/update.rugixb-hash"
  '';
}
