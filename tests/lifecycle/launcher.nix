# QEMU launcher for the appliance node.
#
# The node's own NixOS system never boots. The test script gives QEMU a
# copy-on-write overlay of the factory image, which boots through UEFI without
# any test instrumentation.
{ lib, ... }:
{
  virtualisation = {
    directBoot.enable = false;
    useEFIBoot = true;
    mountHostNixStore = false;
    memorySize = 2048;
    cores = 2;
    # The appliance only reaches the test VLAN, so it receives its address from
    # the server instead of the test framework and has no QEMU user network
    # with its default route. No option removes that network.
    qemu.networkingOptions = lib.mkForce [ ];
    vlans = [ ];
    interfaces.eth1 = {
      vlan = 1;
      assignIP = false;
    };
  };
}
