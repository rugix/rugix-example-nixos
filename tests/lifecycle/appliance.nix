# Test-only changes to the production appliance.
{
  # The demo's bundles contain the public test key. The system ID makes the
  # demo another product, so production appliances refuse its bundles.
  system.image.id = "appliance-demo";

  # The checked-in key is public. Never deploy it.
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-key.pub ];

  # Smaller store slots keep the bundles and their installation fast.
  appliance.layout = {
    storeSlotSize = "1G";
    bootMenuTimeout = 0;
  };
}
