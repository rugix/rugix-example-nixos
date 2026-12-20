"""The Nix expression defines SSH, SSH_PROXY, and SSH_KEY before this file.

These functions reach the appliance through the driver's VSOCK backdoor, so
they work independently of the server's SSH connection.
"""

import getpass
import tempfile
import warnings


def vsock_ssh(*command: str, **kwargs) -> subprocess.CompletedProcess:
    # SSH refuses keys that others can read, like the one in the Nix store.
    with tempfile.NamedTemporaryFile() as key:
        key.write(Path(SSH_KEY).read_bytes())
        key.flush()
        options = {
            "ProxyCommand": f"{SSH_PROXY} %h %p",
            "ProxyUseFdpass": "yes",
            "CheckHostIP": "no",
            "StrictHostKeyChecking": "no",
            "UserKnownHostsFile": "/dev/null",
            "IdentitiesOnly": "yes",
            "LogLevel": "ERROR",
        }
        return subprocess.run(
            [SSH, "-F", "none", "-i", key.name]
            + [f"-o{name}={value}" for name, value in options.items()]
            + [f"root@vsock-mux/{appliance.vsock_host}", *command],
            **kwargs,
        )


def appliance_shell() -> None:
    """Open an interactive root shell on the appliance."""
    vsock_ssh()


def provision_nexigon() -> dict:
    """Pair the appliance with Nexigon Hub and return its device ID and Hub URL.

    The pairing key is read without echo and reaches the provisioning endpoint
    through the standard input of SSH. It is never written to a file.
    """
    with warnings.catch_warnings():
        # Without a terminal, getpass would echo the key.
        warnings.simplefilter("error", getpass.GetPassWarning)
        pairing_key = getpass.getpass("Nexigon pairing key: ").strip()
    result = vsock_ssh(
        "curl -sS --data-binary @- http://127.0.0.1:6947/pair",
        input=pairing_key.encode(),
        capture_output=True,
        check=True,
    )
    response = json.loads(result.stdout)
    if response["status"] != "paired":
        raise RuntimeError(f"Pairing failed: {response['error']}")
    run("test -s /var/lib/nexigon/agent/credentials.json")
    return {"deviceId": response["deviceId"], "hubUrl": response["hubUrl"]}


print("""
Rugix NixOS appliance demo

  start()                                boot the server and the factory image
  appliance_shell()                      open a root shell on the appliance
  install_app("python-web-app-v1")       install an app bundle (also "-v2")
  rollback_app(), activate_app(2)        switch between app generations
  app_status()                           fetch the app's version and start count
  install_system_update("update-v2")     install a system bundle into the spare group
  reboot(spare=True), commit_system()    trial boot the spare group and commit it
  provision_nexigon()                    pair the appliance with Nexigon Hub
""")
