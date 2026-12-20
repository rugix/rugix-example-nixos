# Checks that the initrd selects the store partition of the booted entry and
# refuses to boot for a missing, empty, or unknown entry.
{
  lib,
  runCommand,
  writeShellApplication,
  appliance,
}:
let
  generator =
    appliance.config.boot.initrd.systemd.contents."/etc/systemd/system-generators/store-slot-generator".source;
  test = writeShellApplication {
    name = "slot-selection";
    text = builtins.readFile ./slot-selection.sh;
  };
in
runCommand "slot-selection" { } ''
  ${lib.getExe test} ${generator}
  touch "$out"
''
