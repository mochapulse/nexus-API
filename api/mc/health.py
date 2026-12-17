"""Read-only diagnostics for the configured Minecraft Java systemd unit."""

import asyncio
from dataclasses import asdict
from datetime import datetime, timezone
from ipaddress import IPv4Address
from pathlib import Path
import re
import subprocess

import httpx
import psutil

from api.mc import slp
from api.net.utils import get_public_ip

_UNIT_FIELDS = ("LoadState", "ActiveState", "SubState", "MainPID", "ControlGroup", "WorkingDirectory")
_LOG_BYTES = 128 * 1024
_LOG_LEVEL = re.compile(r"\[[^\[\]\r\n]*/(WARN|ERROR|FATAL)\]")
_CONTROL = re.compile(r"[\x00-\x08\x0b-\x1f\x7f-\x9f]")


def _command(*args: str) -> str:
    """Run one bounded, non-interactive systemd query."""
    return subprocess.run(
        args, check=True, capture_output=True, text=True,
        encoding="utf-8", errors="replace", timeout=2,
    ).stdout


def _server_properties(directory: Path, fallback_port: int) -> tuple[str, int]:
    host, port = "", fallback_port
    for line in (directory / "server.properties").read_text(encoding="utf-8").splitlines():
        key, _, value = line.partition("=")
        if key.strip() == "server-ip":
            host = value.strip()
        elif key.strip() == "server-port":
            port = int(value.strip())
            if not 1 <= port <= 65535:
                raise ValueError("server-port must be between 1 and 65535")
    return host, port


def _java_processes(unit: dict[str, str]) -> list[psutil.Process]:
    """Find the JVM within the service, whose MainPID can be a tmux server."""
    main_pid = int(unit.get("MainPID") or 0)
    if not main_pid:
        return []
    group = unit.get("ControlGroup")
    pids = None
    if group:
        members = Path("/sys/fs/cgroup") / group.lstrip("/") / "cgroup.procs"
        try:
            pids = [int(pid) for pid in members.read_text().split()]
        except OSError:
            pass
    if pids is None:
        main = psutil.Process(main_pid)
        pids = [main_pid, *(process.pid for process in main.children(recursive=True))]

    java = []
    for pid in pids:
        try:
            process = psutil.Process(pid)
            if process.name() == "java":
                java.append(process)
        except psutil.NoSuchProcess:
            continue
    return java


def _log_tail(path: Path, lines: int) -> dict:
    """Read the latest bounded slice of the Forge/vanilla log."""
    with path.open("rb") as log:
        offset = max(0, log.seek(0, 2) - _LOG_BYTES)
        if offset:
            log.seek(offset - 1)
            if log.read(1) != b"\n":
                log.readline(_LOG_BYTES)
        text = log.read(_LOG_BYTES).decode("utf-8", errors="replace")
    recent = [_CONTROL.sub("", line)[:1000] for line in text.split("\n") if line.strip()]
    warnings, errors = [], []
    tick_overruns = 0
    for line in recent:
        level = _LOG_LEVEL.search(line)
        if level:
            (warnings if level[1] == "WARN" else errors).append(line)
        if "Can't keep up!" in line:
            tick_overruns += 1
    return {
        "lines": recent[-lines:],
        "warnings": warnings[-lines:],
        "errors": errors[-lines:],
        "counts": {"warnings": len(warnings), "errors": len(errors), "tick_overruns": tick_overruns},
    }


def _local_snapshot(unit_name: str, fallback_port: int, lines: int) -> dict:
    issues: dict[str, str] = {}
    unit: dict[str, str] = {}
    try:
        output = _command("systemctl", "show", "--no-pager", "--property=" + ",".join(_UNIT_FIELDS), "--", unit_name)
        unit = dict(line.split("=", 1) for line in output.splitlines() if "=" in line)
    except (OSError, subprocess.SubprocessError) as error:
        issues["service"] = str(error)

    directory = Path(unit["WorkingDirectory"]) if unit.get("WorkingDirectory") else None
    host, port = "localhost", fallback_port
    config_source = "MINECRAFT_PORT"
    if directory is not None:
        try:
            host, port = _server_properties(directory, fallback_port)
            config_source = "server.properties"
        except (OSError, ValueError) as error:
            issues["configuration"] = str(error)

    java = []
    try:
        java = _java_processes(unit)
    except psutil.Error as error:
        issues["java"] = str(error)

    sockets: set[tuple[str, int]] = set()
    measured = []
    for process in java:
        try:
            sockets.update(
                (connection.laddr.ip, connection.laddr.port)
                for connection in process.net_connections(kind="tcp")
                if connection.status == psutil.CONN_LISTEN
            )
        except psutil.Error as error:
            issues["listeners"] = str(error)
        try:
            process.cpu_percent()
            measured.append(process)
        except psutil.Error as error:
            issues["java"] = str(error)

    host_cpu = psutil.cpu_percent(interval=0.25)
    java_metrics = []
    for process in measured:
        try:
            java_metrics.append({
                "pid": process.pid,
                "cpu_percent": process.cpu_percent(),
                "rss_bytes": process.memory_info().rss,
            })
        except psutil.Error as error:
            issues["java"] = str(error)

    memory = psutil.virtual_memory()
    swap = psutil.swap_memory()
    disk_metrics = None
    if directory is not None:
        try:
            disk = psutil.disk_usage(directory)
            disk_metrics = {"free_bytes": disk.free, "total_bytes": disk.total, "used_percent": disk.percent}
        except OSError as error:
            issues["disk"] = str(error)

    game_log = None
    if directory is not None:
        try:
            game_log = _log_tail(directory / "logs/latest.log", lines)
        except OSError as error:
            issues["game_log"] = str(error)
    else:
        issues["game_log"] = "Systemd working directory unavailable"

    return {
        "service": {
            "unit": unit_name,
            "load_state": unit.get("LoadState", "unknown"),
            "active_state": unit.get("ActiveState", "unknown"),
            "sub_state": unit.get("SubState", "unknown"),
        },
        "configured": {"host": host, "port": port, "source": config_source},
        "listeners": [{"host": address, "port": number} for address, number in sorted(sockets)],
        "host": {
            "cpu_percent": host_cpu,
            "logical_cpus": psutil.cpu_count(),
            "load_average": psutil.getloadavg(),
            "memory_available_bytes": memory.available,
            "memory_total_bytes": memory.total,
            "swap_used_bytes": swap.used,
            "swap_total_bytes": swap.total,
        },
        "java": java_metrics,
        "disk": disk_metrics,
        "game_log": game_log,
        "issues": issues,
    }


def _journal_tail(unit_name: str, lines: int) -> list[str]:
    output = _command(
        "journalctl", "--no-pager", "--quiet", "--output=short-iso",
        f"--lines={lines}", f"--unit={unit_name}",
    )
    return [_CONTROL.sub("", line)[:1000] for line in output.splitlines()]


async def _public_ipv4() -> str | None:
    async with httpx.AsyncClient(
        transport=httpx.AsyncHTTPTransport(local_address="0.0.0.0"),
    ) as client:
        try:
            async with asyncio.timeout(1.5):
                response = await client.get("https://api.ipify.org")
                response.raise_for_status()
                return str(IPv4Address(response.text.strip()))
        except (httpx.HTTPError, TimeoutError, ValueError):
            pass
        try:
            async with asyncio.timeout(3):
                address = await get_public_ip(client)
            return str(IPv4Address(address)) if address else None
        except (TimeoutError, ValueError):
            return None


async def _probe(snapshot: dict) -> dict:
    configured = snapshot["configured"]
    candidates = [listener for listener in snapshot["listeners"] if listener["port"] == configured["port"]]
    if not candidates and len(snapshot["listeners"]) == 1:
        candidates = snapshot["listeners"]
    targets = [
        ({"0.0.0.0": "127.0.0.1", "::": "::1", "": "localhost"}.get(entry["host"], entry["host"]), entry["port"])
        for entry in candidates or [configured]
    ]
    targets = list(dict.fromkeys(targets))
    results = await asyncio.gather(*(slp.probe(host, port) for host, port in targets))
    index = next((i for i, result in enumerate(results) if result.online), 0)
    host, port = targets[index]
    return {"host": host, "port": port, **asdict(results[index])}


async def collect(unit: str, fallback_port: int, lines: int) -> dict:
    """Collect service, Minecraft, host, network and log observations."""
    async def journal() -> tuple[list[str], str | None]:
        try:
            return await asyncio.to_thread(_journal_tail, unit, lines), None
        except (OSError, subprocess.SubprocessError) as error:
            return [], str(error)

    async def local() -> dict:
        snapshot = await asyncio.to_thread(_local_snapshot, unit, fallback_port, lines)
        snapshot["minecraft"] = await _probe(snapshot)
        return snapshot

    snapshot, (journal_lines, journal_error), public_ip = await asyncio.gather(
        local(), journal(), _public_ipv4(),
    )
    if journal_error:
        snapshot["issues"]["journal"] = journal_error
    if public_ip is None:
        snapshot["issues"]["public_ip"] = "Public IPv4 lookup failed"
    snapshot.update(
        timestamp=datetime.now(timezone.utc).isoformat(),
        public_ip=public_ip,
        journal=journal_lines,
    )
    return snapshot
