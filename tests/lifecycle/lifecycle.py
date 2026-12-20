def expect_app(version: str, generation: int, start_count: int) -> None:
    info = app_info()
    t.assertEqual(info["status"]["state"], "running")
    t.assertEqual(info["lifecycle"]["state"], "active")
    t.assertEqual(int(info["lifecycle"]["generation"]), generation)
    t.assertEqual(app_status(), {"version": version, "startCount": start_count})


def expect_system(active: str, default: str, version: str) -> None:
    t.assertEqual(boot_groups(), (active, default))
    t.assertEqual(system_version(), version)


start()

with subtest("The factory image boots boot group a"):
    expect_system("a", "a", "1")

with subtest("The appliance services are ready"):
    run("curl -sf http://127.0.0.1:7492/api/health")
    server.fail("curl -sf --connect-timeout 3 http://appliance:7492/api/health")
    provisioning = json.loads(server.succeed("curl -sf http://appliance:6947/"))
    t.assertEqual(provisioning["status"], "ready")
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

with subtest("App updates and rollbacks keep the app data"):
    install_app("python-web-app-v2")
    expect_app("2.0.0", generation=2, start_count=2)
    rollback_app()
    expect_app("1.0.0", generation=1, start_count=3)
    activate_app(2)
    expect_app("2.0.0", generation=2, start_count=4)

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
    run("curl -sf http://127.0.0.1:7492/api/health")

with subtest("A delta update installs into boot group a"):
    install_system_update("update-v3-delta")
    reboot(spare=True)
    commit_system()
    expect_system("a", "a", "3")

with subtest("The app and Nexigon provisioning work after all updates"):
    expect_app("2.0.0", generation=2, start_count=8)
    provisioning = json.loads(server.succeed("curl -sf http://appliance:6947/"))
    t.assertEqual(provisioning["status"], "ready")
