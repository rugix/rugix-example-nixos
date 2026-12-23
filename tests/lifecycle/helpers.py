"""The test driver provides the `server` and `appliance` machines and `retry`.

The Nix expression defines FACTORY_IMAGE, WEBROOT, QEMU_IMG, and PRODUCT before
this file. The server controls the appliance over SSH.
"""

import json
import shlex
import subprocess
from datetime import timedelta
from pathlib import Path

APP = "python-web-server"
BOOT_ID_COMMAND = "cat /proc/sys/kernel/random/boot_id"
INSTALL_TIMEOUT = timedelta(minutes=10)


def start() -> None:
    """Start both machines, booting the appliance from a fresh factory image."""
    server.start()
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


# Collected over a fresh connection when a command hangs. The process list
# leaves out kernel threads.
DIAGNOSTICS_COMMAND = """
ps --ppid 2 -p 2 --deselect -o pid,ppid,stat,wchan:32,etime,cmd
for pid in $(pgrep rugix-ctrl); do
  echo "== rugix-ctrl process $pid"
  cat /proc/$pid/status
  for task in /proc/$pid/task/*; do
    echo "-- thread ${task##*/}: $(cat $task/comm)"
    cat $task/stack
  done
done
journalctl -b --no-pager -n 200
dmesg | tail -50
"""


def run(command: str, timeout: timedelta = timedelta(minutes=3)) -> str:
    """Run a shell command on the appliance and return its output."""
    with server.nested(f"appliance must succeed: {command}"):
        status, output = server.execute(
            f"ssh appliance {shlex.quote(command)}", timeout=timeout
        )
        # The driver runs the command under `timeout`, which exits with 124.
        if status == 124:
            _, diagnostics = server.execute(
                f"ssh appliance {shlex.quote(DIAGNOSTICS_COMMAND)}",
                timeout=timedelta(minutes=1),
            )
            server.log(f"diagnostics:\n{diagnostics}")
            raise RuntimeError(f"`{command}` did not finish within {timeout}")
        if status != 0:
            server.log(f"output: {output}")
            raise RuntimeError(f"`{command}` failed with status {status}")
    return output


def wait_until_succeeds(command: str, timeout: timedelta = timedelta(minutes=2)) -> str:
    """Retry a shell command on the appliance until it succeeds."""
    return server.wait_until_succeeds(
        f"ssh appliance {shlex.quote(command)}", timeout=timeout
    )


def run_through_daemon(arguments: str) -> str:
    """Run `rugix-ctrl` unprivileged, like Rugix Admin, so that the daemon
    performs the operation."""
    return run(
        "systemd-run --quiet --wait --pipe --property=DynamicUser=yes"
        " --property=Group=rugix-daemon"
        f" /run/current-system/sw/bin/rugix-ctrl {arguments}"
    )


def listen_addresses(port: int) -> set[str]:
    """Return the addresses on which the appliance listens on a TCP port."""
    sockets = run(f"ss --tcp --listening --numeric --no-header 'sport = :{port}'")
    return {line.split()[3].rsplit(":", 1)[0] for line in sockets.splitlines()}


def wait_for_appliance() -> None:
    wait_until_succeeds("true", timeout=timedelta(minutes=5))
    run("systemctl is-system-running --wait")


def request_reboot(command: str) -> None:
    """Run a command on the appliance that reboots it."""
    # The connection may close before SSH reports the command's status, which
    # SSH reports as 255.
    status, output = server.execute(f"ssh appliance {shlex.quote(command)}")
    if status not in (0, 255):
        raise RuntimeError(f"`{command}` failed with status {status}: {output}")


def reboot(spare: bool = False) -> None:
    """Reboot the appliance and wait until it has booted again."""
    previous = run(BOOT_ID_COMMAND)
    request_reboot(
        "rugix-ctrl system reboot --spare" if spare else "rugix-ctrl system reboot"
    )
    wait_for_reboot(previous)


def wait_for_reboot(previous_boot_id: str) -> None:
    """Wait until the appliance has booted again after the given boot."""

    def rebooted(_last_try: bool) -> bool:
        status, output = server.execute(f"ssh appliance {BOOT_ID_COMMAND}")
        return status == 0 and output != previous_boot_id

    retry(rebooted, timeout=timedelta(minutes=5))
    wait_for_appliance()


def boot_groups() -> tuple[str, str]:
    """Return the active and the default boot group."""
    boot = json.loads(run("rugix-ctrl system info --json"))["boot"]
    return boot["activeGroup"], boot["defaultGroup"]


def system_version() -> str:
    return run(". /etc/os-release && echo $IMAGE_VERSION").strip()


def commit_system() -> None:
    run("rugix-ctrl system commit")


def bundle_args(name: str) -> str:
    """Return the `rugix-ctrl` arguments that install a bundle from the server."""
    bundle_hash = Path(WEBROOT, f"{name}.rugixb-hash").read_text().strip()
    return f"--bundle-hash {bundle_hash} http://server.test/{name}.rugixb"


def bundle_header(name: str) -> dict:
    """Inspect the header of a bundle on the server."""
    return json.loads(
        run(f"rugix-ctrl bundle inspect --json http://server.test/{name}.rugixb")
    )


def install_system_update(name: str) -> None:
    """Install a system bundle into the spare boot group without rebooting."""
    run(
        f"rugix-ctrl update install --reboot no {bundle_args(name)}",
        timeout=INSTALL_TIMEOUT,
    )


def refuse_system_update(name: str) -> str:
    """Try to install a system bundle that the appliance must refuse, and return
    the error."""
    command = f"rugix-ctrl update install --reboot no {bundle_args(name)}"
    status, output = server.execute(
        f"ssh appliance {shlex.quote(command)} 2>&1", timeout=INSTALL_TIMEOUT
    )
    if status == 0:
        raise RuntimeError(f"`{command}` succeeded, but the appliance must refuse it")
    return output


def install_app(name: str) -> None:
    run(f"rugix-ctrl apps install {bundle_args(name)}", timeout=INSTALL_TIMEOUT)


def rollback_app() -> None:
    run_through_daemon(f"apps rollback {APP}")


def activate_app(generation: int) -> None:
    run_through_daemon(f"apps activate {APP} {generation}")


def app_info() -> dict:
    return json.loads(run(f"rugix-ctrl apps info {APP}"))


def app_status() -> dict:
    """Fetch the app's version and start count, waiting until it serves."""
    return json.loads(wait_until_succeeds("curl -sf http://127.0.0.1:8080/status"))
