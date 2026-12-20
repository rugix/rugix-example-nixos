# Checks that the initrd requires the store mount, that the generator selects
# the store partition of the booted entry, and that it refuses to boot for a
# missing, malformed, or unknown entry.
{
  lib,
  runCommand,
  writeShellApplication,
  appliance,
}:
let
  inherit (appliance.config.boot.initrd.systemd) contents units;
  generator = contents."/etc/systemd/system-generators/store-slot-generator".source;
  test = writeShellApplication {
    name = "slot-selection";
    text = builtins.readFile ./slot-selection.sh;
  };
in
runCommand "slot-selection" { } ''
  ${lib.getExe test} ${generator} ${units."initrd-fs.target".unit}/initrd-fs.target
  touch "$out"
''
