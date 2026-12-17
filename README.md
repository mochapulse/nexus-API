# nexus-API

A secure, lightweight 24/7 daemon API to monitor telemetry, sniff systemd logs,
and manage server power states (sleep & shutdown). Built with FastAPI (Python)
and a React + TypeScript + Vite frontend.

## Current State

> **Real telemetry and power management are live — frontend is in progress.**

- **Telemetry** (`/api/v1/telemetry`): Returns live hardware metrics (CPU, RAM,
  swap, NVIDIA/AMD GPU) via `psutil`, NVML, and AMD SMI. Backed by `api/hw/telemetry.py`.
- **Power management** (`/api/v1/power/poweroff`, `/api/v1/power/sleep`): Live
  and functional. Backed by `api/hw/power.py` (`systemctl poweroff/suspend`).
  On success they return `{"poweroff_triggered": "true"}` /
  `{"sleep_triggered": "true"}`. Gated by `DEBUG` — in dev mode the endpoints
  return stub templates instead of executing real commands.
- **DuckDNS dynamic DNS**: Background service (`api/net/duckdns_service.py`)
  automatically updates a DuckDNS subdomain with the host's public IP.
  Runs as a lifespan-managed asyncio task in production — waits for
  connectivity, updates, then sleeps 5 hours. Retries every 5 minutes
  on failure. State visible via `/api/v1/health` (`last_duckdns_update_ms`,
  `connectivity_delay_ms`). Disabled when `DEBUG=true`.
- **CLI** (`api/cli/`): `nexus-API` command with subcommands for config, WOL,
  telemetry (Textual TUI with `-j` JSON mode), health, poweroff, and sleep.
  Cross-platform workstation deploy scripts for Linux (Bash alias) and
  Windows (PowerShell + `.cmd` shim on user PATH).
- **Frontend**: The React app (`App.tsx`) is a scaffold — no UI, no dashboard,
  no API integration.
- **Tests**: 48 pytest tests in `api/test/` (auth matrix, health, telemetry
  shape, power DEBUG-gating, DuckDNS utils and service).

## Architecture

```
nexus-API/
├── api/                 # FastAPI backend
│   ├── main.py          # App entrypoint, route definitions, lifespan
│   ├── config/          # Runtime settings (dotenv) & paths
│   ├── hw/              # Hardware interfaces (telemetry, power)
│   │   ├── telemetry.py # psutil + NVML + AMD SMI metrics collector
│   │   └── power.py     # systemctl poweroff / suspend wrappers
│   ├── net/             # Network utilities (DuckDNS dynamic DNS)
│   │   ├── utils.py     # Async IP detection + DuckDNS updater
│   │   ├── state.py     # Shared metrics for /health endpoint
│   │   └── duckdns_service.py  # Background update loop
│   ├── lib/             # Helpers (JSONC template loader)
│   └── test/            # pytest suite (auth, health, telemetry, power, duckdns)
├── conftest.py          # Shared pytest fixtures
├── daemon/              # Systemd unit for production deployment
│   └── nexus-api.service
├── frontend/            # React 19 + TypeScript + Vite
│   ├── src/             # App components & styles
│   └── public/          # Static assets (favicon.svg)
├── templates/           # Real API response examples (JSONC, tutorial for agents)
├── docs/                # Sphinx documentation (autodoc + Furo theme)
├── cmd/                 # Shell scripts (install, CLI deploy)
└── .github/workflows/   # CI/CD (Sphinx docs → GitHub Pages)
```

## API Endpoints

All business routes live under the versioned `/api/v1` prefix. The root
(`/`) and the API root (`/api/v1/`) redirect to the Swagger UI at `/docs`.

| Method | Path                        | Description                           | Backend           |
|--------|------------------------------|---------------------------------------|-------------------|
| GET    | `/`                          | Redirect to Swagger UI (`/docs`)      | —                 |
| GET    | `/api/v1/`                   | Redirect to Swagger UI (`/docs`)      | —                 |
| GET    | `/api/v1/health`             | Liveness probe (version, uptime, DuckDNS state) | computed live |
| POST   | `/api/v1/power/poweroff`     | Initiate system poweroff              | `api/hw/power.py` |
| POST   | `/api/v1/power/sleep`        | Initiate system sleep                 | `api/hw/power.py` |
| GET    | `/api/v1/telemetry`          | Live CPU, RAM, swap, GPU metrics      | `api/hw/telemetry.py` |
| GET    | `/favicon.ico`               | SVG favicon                           | static file       |

Power endpoints are **DEBUG-gated**: when `DEBUG=true` in `.env` they return
stub templates instead of executing real `systemctl` commands, so the host
cannot be shut down or suspended accidentally during development.

## Prerequisites

- **Python 3.12+** with pip
- **Node.js 22+** + pnpm (for frontend)
- Linux system with systemd (for full telemetry/power features)
- For NVIDIA GPU metrics: NVIDIA drivers with NVML support
- For AMD GPU metrics: ROCm stack with `amdsmi` (`libamd_smi.so`)

## Installation

### 1. Clone

```bash
git clone https://github.com/mochapulse/nexus-API.git
cd nexus-API
```

### 2. Backend (Python API)

**Option A — production install (with systemd service):**

```bash
chmod +x cmd/install.sh
./cmd/install.sh
```

This installs system packages, creates a virtual environment, deploys the
polkit rule for passwordless power/sleep, and enables the systemd service.

**Option B — development install (skip system artifacts):**

```bash
./cmd/install.sh -dev
```

Installs packages, venv, and pip dependencies only. Does NOT deploy polkit
rules or systemd service — ideal for local development.

**Option C — manual:**

```bash
python3 -m venv venv
source venv/bin/activate
pip install --upgrade pip
pip install -r requirements.txt   # or requirements-cli.txt for CLI-only
```

**Run the test suite** (from the repo root, venv active):

```bash
python -m pytest        # full suite
python -m pytest -q     # summary only
```

The 48 tests in `api/test/` cover the auth matrix (X-API-Key), health
payload, telemetry shape, the DEBUG-gating of the power endpoints, and
the DuckDNS utilities and background service. `systemctl` is always
mocked — the suite can never power off or suspend the host.

**Environment configuration:**

Copy the example env file if it doesn't already exist (the API does this
automatically on startup, but you can do it manually):

```bash
cp api/.env.example api/.env
```

Edit `api/.env` to adjust settings:

| Variable  | Default     | Description                      |
|-----------|-------------|----------------------------------|
| `APP_NAME`| `Nexus API` | App title shown in docs & root   |
| `PORT`    | `8000`      | Server listen port               |
| `DEBUG`   | `True`      | Hot-reload, verbose logging      |
| `API_KEY` | *(empty)*   | Shared secret for `X-API-Key` header; **required in production** |
| `DUCKDNS_DOMAIN` | *(empty)* | DuckDNS subdomain (e.g. `"nexus-coffee"`); **service disabled when empty** |
| `DUCKDNS_TOKEN` | *(empty)* | DuckDNS API token; **service disabled when empty** |
| `NEXUS_IP` | `localhost` | Nexus API server IP for CLI requests |
| `NEXUS_PORT` | `8000` | Nexus API server port for CLI requests |
| `ESP_IP` | *(empty)* | ESP32 device IP for WOL and status |
| `ESP_PORT` | *(empty)* | ESP32 device HTTPS port |
| `ESP_API_KEY` | *(empty)* | ESP32 API key for `X-API-Key` header |

> **Authentication**: every `/api/v1` endpoint requires an `X-API-Key`
> header matching `API_KEY`. The docs (`/docs`, `/redoc`, `/openapi.json`)
> stay public. In DEBUG mode an unset key is allowed for convenience; in
> production an unset key returns HTTP 503 — the server refuses to serve
> unauthenticated.

### 3. Frontend

```bash
cd frontend
pnpm install
```

## Running

### Start the API server

```bash
source venv/bin/activate
python -m api.main
```

The server starts on `http://0.0.0.0:8000` (configurable via `PORT` in `.env`).

Verify it's running:

```bash
curl -i http://localhost:8000/        # 307 → /docs (Swagger UI) — public

# All /api/v1 endpoints need the key from api/.env:
curl -H "X-API-Key: $API_KEY" http://localhost:8000/api/v1/health
# {"status":"ok","version":"0.2.2","uptime_seconds":655,"timestamp":1718800000,"last_duckdns_update_ms":null,"connectivity_delay_ms":null}

curl -H "X-API-Key: $API_KEY" http://localhost:8000/api/v1/telemetry
# {"uptime_seconds":655,"cpu":{"overall_usage_percent":8.9,...},...}

curl -i http://localhost:8000/api/v1/health    # no key → 401 Unauthorized
```

### Systemd service (production)

After running `./cmd/install.sh`, the `nexus-api` service is enabled for
autostart. To start it immediately:

```bash
sudo systemctl start nexus-api
```

```bash
systemctl status nexus-api      # check service health
journalctl -u nexus-api -f      # tail logs
sudo systemctl stop nexus-api   # stop the service
```

### Update the server deployment

The production server runs the API straight from a git checkout, so an
update is: pull the code **and the tags**, then restart the service.

```bash
# 1. Pull the new release (code + tags)
cd ~/nexus-API
git pull origin main
git fetch --tags

# 2. Install any new dependencies (when requirements.txt changed)
source venv/bin/activate
pip install -r requirements.txt   # or requirements-cli.txt for CLI-only

# 3. Restart — the version is read at startup, so a restart is required
sudo systemctl restart nexus-api
```

> **Why `fetch --tags`?** The API version is derived from the nearest git
> tag (`git describe`). If the server never receives the new tag it keeps
> reporting the previous version even though the code is new — the release
> tag and the code must arrive together.

**Verify the update:**

```bash
systemctl status nexus-api                        # active (running)

# Health must report the new version (port from api/.env on the server)
curl -H "X-API-Key: <API_KEY>" http://localhost:47102/api/v1/health
# {"status":"ok","version":"0.2.2", ...}

journalctl -u nexus-api -n 20                      # startup log has no errors
```

If the version does not match the tag you just pushed, re-check that the
tags arrived (`git tag -l 'v*'` on the server) and that the service was
restarted after the pull.

### Start the frontend dev server

```bash
cd frontend
pnpm dev
```

The Vite dev server starts on `http://localhost:5173` by default.

### Build frontend for production

```bash
cd frontend
pnpm build
```

Output goes to `frontend/dist/`.

## CLI

The `nexus-API` command-line interface provides direct access to the Nexus
API and ESP32 device without needing curl or a browser.

```bash
# From a workstation deploy (after deploy-cli-linux.sh or deploy-cli-windows.ps1):
nexus-API <command> [args]

# Or run directly from the repo:
python -m api.cli <command> [args]
```

| Command | Description | Target |
|---------|-------------|--------|
| `config` | Open `.env` in VS Code | Local |
| `wol` | Send WOL packet to ESP32 | ESP (HTTPS) |
| `health` | Print health status | Nexus API |
| `telemetry` | Launch TUI dashboard | Nexus API (default) |
| `telemetry esp` | Launch ESP TUI dashboard | ESP32 (HTTPS) |
| `telemetry -j` | Print raw JSON (polling) | Nexus API (default) |
| `telemetry -j esp` | Print raw JSON (polling) | ESP32 (HTTPS) |
| `poweroff` | Power off server (with confirmation) | Nexus API |
| `sleep` | Put server to sleep (with confirmation) | Nexus API |
| `mc-server active <D> [threshold <T>]` | Arm the Minecraft watchdog | Nexus API |
| `mc-server disable` | Disarm the Minecraft watchdog | Nexus API |
| `mc-server status` | Show Minecraft watchdog status | Nexus API |
| `mc-server health [--lines N] [-j]` | Show live Minecraft diagnostics | Nexus API |

### Telemetry TUI

The telemetry command launches a full-screen Textual dashboard:

- **Nexus** (`telemetry` or `telemetry nexus`): CPU sparkline with per-core
  bars, RAM/Swap progress bars with gradient colors, GPU cards (usage, VRAM,
  temperature), power sensors, and power supply status.
- **ESP** (`telemetry esp`): Network info (Wi-Fi RSSI sparkline), memory
  gauges (heap/stack progress bars), device details (chip model, flash,
  features), firmware info, and PlotextPlot time-series charts for heap
  and RSSI history.

Press `q` to quit.

### JSON output mode

Add `-j` / `--json` to any telemetry command to print pretty-printed JSON
instead of the TUI. Polls every 2 seconds, clearing the screen on each
refresh. Useful for piping to `jq` or logging:

```bash
nexus-API telemetry -j          # Nexus API telemetry as JSON
nexus-API telemetry -j esp      # ESP32 status as JSON
nexus-API telemetry -j | jq .cpu.overall_usage_percent
```

Press `Ctrl+C` to stop.

### DEBUG gating

`wol`, `poweroff`, and `sleep` are blocked when `DEBUG=true` to prevent
accidental actions during development.

### Minecraft server watchdog

```bash
nexus-API mc-server active 5h threshold 10m   # arm for 5h, poweroff after 10m empty
nexus-API mc-server active 1h-30m              # arm for 1h30m, default 30m threshold
nexus-API mc-server disable                    # disarm now
nexus-API mc-server status                     # armed?, time left, empty counter, players
```

Arms a server-side watchdog that restarts Minecraft when it is unreachable
and powers off the host once it is reachable with 0 players for the
threshold (default 30m). The watchdog state lives in memory on the Nexus
host only, so it is always disarmed after a reboot — re-arm it with
`active` after the server comes back up. Durations use the compact format
`5h`, `30m`, `1h-30m`. `DEBUG=true` sends no request and prints a
placeholder response instead, same as `poweroff`/`sleep`. See
`IMPLEMENT_MC_WATCHDOG.md` for the full design.

**Server-side setup** (once per Nexus host): set `MINECRAFT_PORT` and
`MINECRAFT_SERVICE` in the server's `api/.env` if they differ from the
defaults (`25565`, `mc-server-create`), then re-run `./cmd/install.sh` to
install the polkit rule that lets `nexus-api` restart that one systemd
unit (or install `/etc/polkit-1/rules.d/20-nexus-mc-server.rules`
manually — see `cmd/install.sh`), and restart the service:

```bash
sudo systemctl restart nexus-api
```

### Minecraft server health

```bash
nexus-API mc-server health
nexus-API mc-server health --lines 50
nexus-API mc-server health -j
```

The command reads a snapshot from the authenticated
`GET /api/v1/mc-server/health` endpoint. It reports the systemd unit state,
the bind address and port from `server.properties`, the JVM's TCP listeners,
and a local Minecraft Java status probe with version, players and latency.
The public IPv4 is the Nexus host's Internet-facing address as seen by an
IP lookup service. To verify that players can connect through the router,
probe the published port from another network.

Host CPU is sampled over about 250 ms. Compare the 1-, 5- and 15-minute load
averages with the number of logical CPUs. The JVM CPU percentage is relative
to one CPU, so it can exceed 100%. JVM RAM is resident memory (RSS) and
includes more than the Java heap. The output also shows host RAM available,
swap usage, and free space on the filesystem containing the Minecraft server.

`--lines` controls the number of lines displayed per log section (1–100,
default 20). The command shows the tail of `logs/latest.log`, warnings and
errors from the same bounded sample (up to 128 KiB), and recent unit journal
entries. Repeated `Can't keep up!` warnings indicate tick overruns. Compare
them with resource usage during the slowdown. The Nexus API user needs
read access to the Minecraft working directory and unit journal. In
`DEBUG` mode the command displays sample data.

### CLI Workstation Deploy

The CLI is an HTTP client — it needs only `httpx`, `python-dotenv`,
`textual`, `plotext`, and `textual-plotext`. Deploy scripts create an
isolated workspace in `~/.nexus-API/workstation/` with a production `.env`
(`DEBUG=false` enforced) and a virtualenv with pinned CLI dependencies.
The full `requirements.txt` is NOT used; `requirements-cli.txt` pins only
what the CLI needs.

#### Linux

**Step 1 — Deploy:**

```bash
bash cmd/deploy-cli-linux.sh
```

**Expected output:**

```
Creating ~/.nexus-API/workstation ...
Created workstation .env (DEBUG=false)
Creating virtualenv ...
Installing/updating dependencies ...
Added alias to ~/.bashrc
--------------------------------------
  Deploy complete
--------------------------------------
  .env:     ~/.nexus-API/workstation/.env  (DEBUG=false)
  venv:     ~/.nexus-API/workstation/venv
  alias:    nexus-API
  shell:    ~/.bashrc
--------------------------------------
Run:  source ~/.bashrc
Then: nexus-API --help
```

**Step 2 — Reload shell and verify:**

```bash
source ~/.bashrc
nexus-API --help
```

**Step 3 — Point at your server:**

Edit the workstation `.env` to set `NEXUS_IP` and `NEXUS_PORT`:

```bash
nano ~/.nexus-API/workstation/.env
```

**Step 4 — Test:**

```bash
nexus-API health
```

#### Windows

**Prerequisites:** Python 3.12+ installed (from python.org or
`winget install Python.Python.3.12`).

**Step 1 — Clone and deploy:**

```powershell
git clone https://github.com/mochapulse/nexus-API.git
cd nexus-API
powershell -ExecutionPolicy Bypass -File cmd\deploy-cli-windows.ps1
```

> **Why `-ExecutionPolicy Bypass`?** Windows PowerShell 5 has a default
> `Restricted` execution policy that blocks `.ps1` files. This flag is
> per-invocation only — it does not change your system policy.

**Expected output:**

```
Script Location: C:\Users\you\nexus-API\cmd
Project Root:    C:\Users\you\nexus-API

Creating C:\Users\you\.nexus-API\workstation ...
Created workstation .env (DEBUG=false)
Found Python 3.12 via py launcher

Creating virtualenv ...
Installing/updating dependencies ...

Wrote shim: C:\Users\you\.nexus-API\workstation\bin\nexus-API.cmd
Added to user PATH: C:\Users\you\.nexus-API\workstation\bin

--------------------------------------
  Deploy complete
--------------------------------------
  .env:   C:\Users\you\.nexus-API\workstation\.env  (DEBUG=false)
  venv:   C:\Users\you\.nexus-API\workstation\venv
  alias:  nexus-API
  shim:   C:\Users\you\.nexus-API\workstation\bin\nexus-API.cmd
  shell:  User PATH
--------------------------------------

Open a NEW terminal, then run:
  nexus-API --help
```

**Step 2 — Open a NEW terminal** (PATH changes do not apply to the current
session), then verify:

```powershell
nexus-API --help
```

**Step 3 — Point at your server:**

```powershell
notepad $env:USERPROFILE\.nexus-API\workstation\.env
```

Set `NEXUS_IP` and `NEXUS_PORT` to match your Nexus server, save, close.

**Step 4 — Test:**

```powershell
nexus-API health
```

**Expected output:**

```
Nexus API: http://192.168.1.17:8000/api/v1
  Status:             ok
  Version:            0.3.0
  Uptime:             2h 15m 30s
  Timestamp:          2026-08-13T10:30:00
  Last DNS update:    1723527600000
  Connectivity ms:    245
```

#### Windows notes

- The deploy creates `%USERPROFILE%\.nexus-API\workstation\bin\nexus-API.cmd`
  and prepends it to the **user PATH**. Works in cmd, PowerShell, and
  Windows Terminal.
- Re-running is idempotent — safe to run multiple times.
- The script tries `python` directly before `py -3` (more reliable on some
  systems). If venv creation fails, it prints the exact manual command to try.
- The `.ps1` script is pure ASCII — no encoding issues on PowerShell 5.

#### Uninstall

```powershell
# Remove the workspace
Remove-Item -Recurse -Force $env:USERPROFILE\.nexus-API

# Remove from user PATH (PowerShell)
[Environment]::SetEnvironmentVariable('Path', (
    [Environment]::GetEnvironmentVariable('Path','User') -replace
    ';C:\\Users\\[^;]+\\.nexus-API\\workstation\\bin'
), 'User')
```

## Releases

Releases are **git tags**. The API version is derived automatically at
startup from the nearest `v*` tag reachable from HEAD
(`git describe --tags --abbrev=0 --dirty --match v*`), so bumping the
version is a one-step tag operation — no file edits, no commits.

### Versioning rules (SemVer)

| Bump   | When                                   | Example       |
|--------|----------------------------------------|---------------|
| MAJOR  | Breaking change (renamed routes, removed fields) | `v1.0.0` |
| MINOR  | New feature (new endpoint, new fields) | `v0.2.0` |
| PATCH  | Bugfix                                 | `v0.1.1` |

### Release steps

```bash
# 1. Everything committed and pushed on main
git status                  # clean tree
git push origin main

# 2. Tag the current HEAD with the next version
git tag v0.1.1

# 3. Publish the tag
git push origin v0.1.1

# 4. Verify — the running API now reports the new version
curl http://localhost:8000/api/v1/health
# {"status":"ok","version":"0.1.1","uptime_seconds":42,"timestamp":...}
```

### How the version behaves

- **Git checkout deployment**: version = last tag reachable from HEAD
  (e.g. `0.1.1`), plus a `-dirty` suffix when the working tree has
  uncommitted changes (`0.1.1-dirty`).
- **Non-git deployment** (tarball, copied files): no tag lookup possible,
  the fallback constant `_FALLBACK_VERSION` in `api/__init__.py` is used.
  Bump it manually there, or deploy a git checkout.
- The version surfaces in `GET /api/v1/health` and in the OpenAPI/Swagger
  UI at `/docs`.

## Documentation

Sphinx docs live in `docs/` and use the Furo theme with autodoc from source.

```bash
source venv/bin/activate
sphinx-build -b html docs/ docs/_build/html
```

Open `docs/_build/html/index.html` in a browser, or serve with:

```bash
python -m http.server -d docs/_build/html
```

Docs are automatically built and deployed to GitHub Pages on every push to
`main` via the workflow at `.github/workflows/docs.yml`.

## CI/CD

| Workflow   | Trigger                   | Action                            |
|------------|---------------------------|-----------------------------------|
| `docs.yml` | push/PR to `main`         | Build Sphinx docs, deploy to Pages|

## Tech Stack

| Layer    | Technology                       |
|----------|----------------------------------|
| Backend  | FastAPI, Uvicorn                 |
| Config   | python-dotenv                    |
| CLI      | httpx, Textual, plotext          |
| HW       | psutil, nvidia-ml-py, amdsmi (optional)|
| Docs     | Sphinx, Furo theme, autodoc      |
| Frontend | React 19, TypeScript, Vite       |
| Linting  | ESLint, typescript-eslint        |
| Package  | pnpm                             |
| CI/CD    | GitHub Actions                   |
