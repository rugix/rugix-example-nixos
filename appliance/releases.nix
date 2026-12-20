# Factory image and system update bundles of an appliance configuration.
#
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

  # One payload per boot group slot, named after the slot it is installed into.
  mkUpdate =
    system:
    let
      inherit (system.config.system.build) updatePayloads;
    in
    mkBundle {
      name = "update";
      inherit (system.config.system.image) version;
      manifest = {
        update-type = "full";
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

  update-v2 = mkUpdate (withVersion "2");
  update-v3 = mkUpdate (withVersion "3");
in
{
  image-v1 = (withVersion "1").config.system.build.image;
  inherit update-v2 update-v3;
  # Without explicit slots, the bundler would diff the new boot payload against
  # the old system payload.
  update-v3-delta = runCommand "update-2-3-delta" { nativeBuildInputs = [ rugix-bundler ]; } ''
    mkdir "$out"
    rugix-bundler delta --slot system --slot boot \
      ${update-v2}/update.rugixb ${update-v3}/update.rugixb "$out/update.rugixb"
    rugix-bundler hash "$out/update.rugixb" > "$out/update.rugixb-hash"
  '';
}
