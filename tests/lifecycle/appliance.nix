# Test-only changes to the production appliance.
{
  # Root login with the checked-in test key lets the test control the
  # appliance. Never deploy this key.
  services.openssh.enable = true;
  users.users.root.openssh.authorizedKeys.keyFiles = [ ./ssh-key.pub ];

  # Smaller store slots keep the bundles and their installation fast.
  appliance.layout = {
    storeSlotSize = "1G";
    bootMenuTimeout = 0;
  };
}
