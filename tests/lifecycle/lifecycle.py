def expect_app(version: str, generation: int, start_count: int) -> None:
    info = app_info()
    t.assertEqual(info["status"]["state"], "running")
    t.assertEqual(info["lifecycle"]["state"], "active")
    t.assertEqual(int(info["lifecycle"]["generation"]), generation)
    t.assertEqual(app_status(), {"version": version, "startCount": start_count})


def expect_system(active: str, default: str, version: str) -> None:
    t.assertEqual(boot_groups(), (active, default))
    t.assertEqual(system_version(), version)


def expect_provisioning_ready() -> None:
    provisioning = server.wait_until_succeeds(
        "curl -sf http://appliance:6947/", timeout=timedelta(minutes=2)
    )
    t.assertEqual(json.loads(provisioning)["status"], "ready")


start()
machine_id = run("cat /etc/machine-id")

with subtest("The factory image boots boot group a"):
    expect_system("a", "a", "1")

with subtest("The appliance services are ready"):
    wait_until_succeeds("curl -sf http://127.0.0.1:7492/api/health")
    t.assertEqual(listen_addresses(7492), {"127.0.0.1"})
    expect_provisioning_ready()
    run("docker compose version")
    components = json.loads(run("rugix-ctrl components list"))["components"]
    t.assertIn(
        "runtime.docker-compose",
        [loaded["component"]["id"] for loaded in components],
    )

with subtest("App version 1 installs from its bundle without a default route"):
    t.assertEqual(run("ip route show default"), "")
    install_app("python-web-app-v1")
    expect_app("1.0.0", generation=1, start_count=1)
    image = run(
        f"docker ps --filter label=com.docker.compose.project={APP} --format '{{{{.Image}}}}'"
    )
    t.assertTrue(image.startswith(f"localhost/rugix-apps/{APP}/"), image)
    t.assertEqual(listen_addresses(8080), {"127.0.0.1"})

with subtest("App updates and rollbacks keep the app data"):
    install_app("python-web-app-v2")
    expect_app("2.0.0", generation=2, start_count=2)
    rollback_app()
    expect_app("1.0.0", generation=1, start_count=3)
    activate_app(2)
    expect_app("2.0.0", generation=2, start_count=4)

with subtest("System bundles declare their version and the appliance's product"):
    for name, version in [("update-v2", "2"), ("update-v3-delta", "3")]:
        header = bundle_header(name)
        t.assertEqual(header.get("version"), version)
        t.assertEqual(header.get("products"), [PRODUCT])

with subtest("The demo appliance refuses a system bundle of the production appliance"):
    error = refuse_system_update("production-product")
    t.assertIn(f"not built for the product {json.dumps(PRODUCT)}", error)
    expect_system("a", "a", "1")

with subtest("A system update that is not committed falls back to boot group a"):
    install_system_update("update-v2")
    reboot(spare=True)
    expect_system("b", "a", "2")
    reboot()
    expect_system("a", "a", "1")

with subtest("A committed system update keeps the app and its data"):
    reboot(spare=True)
    commit_system()
    expect_system("b", "b", "2")
    expect_app("2.0.0", generation=2, start_count=7)
    wait_until_succeeds("curl -sf http://127.0.0.1:7492/api/health")

with subtest("A delta update installs into boot group a"):
    install_system_update("update-v3-delta")
    reboot(spare=True)
    commit_system()
    expect_system("a", "a", "3")

with subtest("An unknown boot entry stops the boot, and the appliance falls back"):
    run("cp /boot/EFI/Linux/nixos-a.efi /boot/EFI/Linux/nixos-c.efi")
    run("bootctl set-oneshot nixos-c.efi")
    previous = run(BOOT_ID_COMMAND)
    request_reboot("systemctl reboot")
    appliance.wait_for_console_text("unknown boot entry 'nixos-c.efi'")
    wait_for_reboot(previous)
    expect_system("a", "a", "3")
    run("rm /boot/EFI/Linux/nixos-c.efi")

with subtest("The app, Nexigon provisioning, and identity survive all updates"):
    expect_app("2.0.0", generation=2, start_count=9)
    expect_provisioning_ready()
    t.assertEqual(run("cat /etc/machine-id"), machine_id)
