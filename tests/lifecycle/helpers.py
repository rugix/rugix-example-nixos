"""Appliance controls shared by the lifecycle test and the interactive demo.

The test driver provides the `server` and `appliance` machines and `retry`. The
Nix expression defines FACTORY_IMAGE, WEBROOT, and QEMU_IMG before this file.
The server controls the appliance over SSH.
"""

import json
import shlex
import subprocess
from pathlib import Path

APP = "python-web-server"


def start() -> None:
    """Start both machines, booting the appliance from a fresh factory image."""
    server.start()
    # The overlay keeps the factory image in the Nix store unchanged.
    subprocess.run(
        [
            QEMU_IMG,
            "create",
            "-q",
            "-f",
            "qcow2",
            "-F",
            "raw",
            "-b",
            FACTORY_IMAGE,
            str(appliance.state_dir / "appliance.qcow2"),
        ],
        check=True,
    )
    appliance.start(allow_reboot=True)
    wait_for_appliance()


def run(command: str) -> str:
    """Run a shell command on the appliance and return its output."""
    return server.succeed(f"ssh appliance {shlex.quote(command)}")


def wait_for_appliance() -> None:
    """Wait until the appliance accepts SSH and has finished booting."""
    server.wait_until_succeeds("ssh appliance true", timeout=300)
    run("systemctl is-system-running --wait")


def boot_id() -> str:
    return run("cat /proc/sys/kernel/random/boot_id").strip()


def reboot(spare: bool = False) -> None:
    """Reboot the appliance, into the spare boot group if requested."""
    previous = boot_id()
    command = (
        "rugix-ctrl system reboot --spare" if spare else "rugix-ctrl system reboot"
    )
    # The connection may close before SSH reports the command's status.
    server.execute(f"ssh appliance {shlex.quote(command)}")

    def rebooted(_last_try: bool) -> bool:
        status, output = server.execute(
            "ssh appliance cat /proc/sys/kernel/random/boot_id"
        )
        return status == 0 and output.strip() != previous

    retry(rebooted, timeout_seconds=300)
    wait_for_appliance()


def boot_groups() -> tuple[str, str]:
    """Return the active and the default boot group."""
    boot = json.loads(run("rugix-ctrl system info --json"))["boot"]
    return boot["activeGroup"], boot["defaultGroup"]


def system_version() -> str:
    return run(". /etc/os-release && echo $IMAGE_VERSION").strip()


def commit_system() -> None:
    run("rugix-ctrl system commit")


def bundle_source(name: str) -> str:
    """Return the URL of a bundle on the server with its expected hash."""
    bundle_hash = Path(WEBROOT, f"{name}.rugixb-hash").read_text().strip()
    return f"--bundle-hash {bundle_hash} http://server.test/{name}.rugixb"


def install_system_update(name: str) -> None:
    """Install a system bundle into the spare boot group without rebooting."""
    run(f"rugix-ctrl update install --reboot no {bundle_source(name)}")


def install_app(name: str) -> None:
    run(f"rugix-ctrl apps install {bundle_source(name)}")


def rollback_app() -> None:
    run(f"rugix-ctrl apps rollback {APP}")


def activate_app(generation: int) -> None:
    run(f"rugix-ctrl apps activate {APP} {generation}")


def app_info() -> dict:
    return json.loads(run(f"rugix-ctrl apps info {APP}"))


def app_status() -> dict:
    """Fetch the app's version and start count, waiting until it serves."""
    output = server.wait_until_succeeds(
        "ssh appliance curl -sf http://127.0.0.1:8080/status", timeout=120
    )
    return json.loads(output)
