"""Regression coverage for Minecraft health on LAN-bound, tmux-managed deployments."""

import json
import sys
from types import SimpleNamespace
from unittest.mock import AsyncMock

from api.cli import main as cli_main
from api.cli import commands
import api.config.runtime as runtime
from api.lib.templates import load_template
from api.mc import health, slp


async def test_probe_prefers_detected_listener_over_stale_default(monkeypatch):
    status = slp.McStatus(True, 0, 20, "1.20.1", "Minecraft", 1.3, None)
    probe = AsyncMock(return_value=status)
    monkeypatch.setattr(slp, "probe", probe)

    result = await health._probe({
        "configured": {"host": "localhost", "port": 25565},
        "listeners": [{"host": "192.168.1.50", "port": 37294}],
    })

    probe.assert_awaited_once_with("192.168.1.50", 37294)
    assert result["online"] is True
    assert result["port"] == 37294


def test_java_is_discovered_beneath_tmux(monkeypatch):
    java = SimpleNamespace(pid=20, name=lambda: "java")
    tmux = SimpleNamespace(pid=10, name=lambda: "tmux", children=lambda **_: [java])
    processes = {10: tmux, 20: java}
    monkeypatch.setattr(health.psutil, "Process", processes.__getitem__)

    assert health._java_processes({"MainPID": "10"}) == [java]


def test_recent_log_keeps_earlier_problems(tmp_path):
    log = tmp_path / "latest.log"
    log.write_text(
        "x" * health._LOG_BYTES + "\n"
        "[Server thread/ERROR] example failure\n"
        "[Server thread/WARN] Can't keep up!\n"
        "[Server thread/INFO] latest event\n"
    )
    result = health._log_tail(log, 1)

    assert result == {
        "lines": ["[Server thread/INFO] latest event"],
        "warnings": ["[Server thread/WARN] Can't keep up!"],
        "errors": ["[Server thread/ERROR] example failure"],
        "counts": {"warnings": 1, "errors": 1, "tick_overruns": 1},
    }


def test_health_route_has_auth_and_bounds_log_reads(client, auth_headers, monkeypatch):
    monkeypatch.setattr(runtime, "DEBUG", False)
    collector = AsyncMock(return_value={"service": {"active_state": "inactive"}})
    monkeypatch.setattr(health, "collect", collector)
    path = "/api/v1/mc-server/health"

    assert client.get(path).status_code == 401
    assert client.get(path, params={"lines": 101}, headers=auth_headers).status_code == 422
    collector.assert_not_awaited()

    response = client.get(path, params={"lines": 7}, headers=auth_headers)
    assert response.status_code == 200
    assert response.headers["Cache-Control"] == "no-store"
    assert response.json()["service"]["active_state"] == "inactive"
    collector.assert_awaited_once_with(runtime.MINECRAFT_SERVICE, runtime.MINECRAFT_PORT, 7)


def test_health_cli_json_is_pipeable(client, auth_headers, monkeypatch, capsys):
    monkeypatch.setattr(runtime, "DEBUG", False)
    snapshot = load_template("get-mc-server-health")
    collector = AsyncMock(return_value=snapshot)
    monkeypatch.setattr(health, "collect", collector)
    monkeypatch.setattr(
        commands, "nexus_get",
        lambda path, *, timeout: client.get(f"/api/v1/{path}", headers=auth_headers),
    )
    monkeypatch.setattr(sys, "argv", ["nexus-API", "mc-server", "health", "--lines", "1", "-j"])

    cli_main()

    captured = capsys.readouterr()
    assert json.loads(captured.out) == snapshot
    assert not captured.err
    collector.assert_awaited_once_with(runtime.MINECRAFT_SERVICE, runtime.MINECRAFT_PORT, 1)
