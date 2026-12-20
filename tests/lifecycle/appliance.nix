# Test-only changes to the production appliance.
{
  # The checked-in key is public. Never deploy it.
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-key.pub ];

  # Smaller store slots keep the bundles and their installation fast.
  appliance.layout = {
    storeSlotSize = "1G";
    bootMenuTimeout = 0;
  };
}
