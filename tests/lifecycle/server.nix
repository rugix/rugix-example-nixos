# The appliance's network: DHCP and DNS, an HTTP server with the bundles, and
# SSH access to the appliance for the test script.
{ webroot }:
{
  networking.firewall = {
    allowedTCPPorts = [
      53
      80
    ];
    allowedUDPPorts = [
      53
      67
    ];
  };

  services.dnsmasq = {
    enable = true;
    settings = {
      interface = "eth1";
      bind-interfaces = true;
      dhcp-range = "192.168.1.100,192.168.1.199";
      # The router option without data sends no router, which leaves the
      # appliance without a default route. Every install comes from the server.
      dhcp-option = "option:router";
      # The appliance's resolver only sends qualified names to DNS, so dnsmasq
      # serves the names in /etc/hosts as `<name>.test`.
      domain = "test";
      expand-hosts = true;
      # The test network has no upstream DNS server; waiting for one would
      # stall every lookup that dnsmasq cannot answer itself.
      no-resolv = true;
    };
  };

  services.nginx = {
    enable = true;
    virtualHosts.server = {
      default = true;
      root = webroot;
    };
  };

  environment.etc."ssh/appliance-key" = {
    source = ./ssh-key;
    mode = "0400";
  };
  # OpenSSH rejects included config files that root does not own. The
  # interactive driver shares the host's Nix store, whose owner depends on the
  # host, so the server leaves out the VSOCK proxy config that it does not use.
  programs.ssh.systemd-ssh-proxy.enable = false;
  programs.ssh.extraConfig = ''
    Host appliance
      User root
      IdentityFile /etc/ssh/appliance-key
      StrictHostKeyChecking accept-new
      BatchMode yes
      ConnectTimeout 5
      ServerAliveInterval 5
  '';
}
