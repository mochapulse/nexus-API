# nexus-API

Rust rewrite of the Nexus API, as two programs with one `VERSION`:

| Program | What it is | Source |
|---|---|---|
| `nexus_cli` | Command line for your machines. It reports and updates itself for now. | `src/nexus_cli/` |
| `nexus_api` | API server for the host. It only answers a health check for now. | `src/nexus_api/` |

`src/common/` holds what both share. `nexus-API` (hyphen) is the legacy Python CLI: keep it while `wol`,
`health`, `poweroff`, `sleep`, `telemetry` and `mc-server` are not rewritten. Nothing here removes it.

Releases before v0.0.5 called the command line `nexus_api`. They are not supported: the installers refuse
them, and an old `nexus_api` command line has to be removed by hand.

## Requirements

Rust 1.87 or newer (edition 2024).

## Build, run, test

```bash
cargo build
NEXUS_API_HOME="$(mktemp -d)" cargo run --bin nexus_cli    # prints the help
cargo run --bin nexus_cli -- -v                             # prints "nexus-cli <VERSION>"
cargo run --bin nexus_api                                   # serves on port 47103, all interfaces
cargo fmt --check
cargo clippy --all-targets --locked -- -D warnings
cargo test --locked
```

Program data lives in `~/.nexus_api` (`db/`, `cache/`, `logs/`), created by the commands that need
it; none of the commands below does. Set `NEXUS_API_HOME` to use another directory; do so for every
test and manual run until the program is production-ready. Logs go to stderr as `[YYYY-MM-DD HH:MM:SS.mmm] LEVEL target message`;
`NO_COLOR` turns colors off and `FORCE_COLOR` forces them on.

## API server

```bash
nexus_api                       # listens on 0.0.0.0:47103, every interface
nexus_api -b 0.0.0.0:8080       # or --bind, or the NEXUS_API_BIND variable
curl http://127.0.0.1:47103/api/v1/health
# {"status":"ok","version":"0.0.6","uptime_seconds":3}
```

There is no authentication yet: anyone who can reach the port can call it, so keep it off untrusted
networks (`-b 127.0.0.1:47103` limits it to this machine). `Ctrl+C` or SIGTERM stop it: requests still open
get 5 seconds to finish, then their connections are dropped. Releases ship it only as
`nexus_api-<version>-x86_64-unknown-linux-gnu.tar.gz`; the installers do not install it.

## Commands

| Command | What it does |
| --- | --- |
| `nexus_cli` | Prints the help (also `-h`, `--help`, `help`). |
| `nexus_cli -v` | Prints one line, `nexus-cli <VERSION>` (also `-V`, `--version`). |
| `nexus_cli -s` | Prints the status of this binary, offline: version, executable path, how it was installed (user prefix, system package, cargo, unknown), target and data home (also `version`). |
| `nexus_cli -u` | Installs the latest release, only when it is newer (also `update`, `upgrade`). |
| `nexus_cli -u -c` | Shows the installed and latest versions and installs nothing (`--check`). Combines with a source flag. |
| `nexus_cli -u -r <tag>` | Installs that release, even when it is older (`--release`). |
| `nexus_cli -u -m` | Builds and installs the latest commit of `main` (`--main`). |
| `nexus_cli -u -b <name>` | Builds and installs the latest commit of that branch (`--branch`). |

At most one of `-r`, `-m` and `-b` may be given.

`update` needs no `curl` or `irm` typed by hand: it runs the [installer](#install) from `main` as a
subprocess (`bash` with `curl` on Linux, Windows PowerShell on Windows) and returns its exit code.
A binary in `<prefix>/bin` is updated in that prefix; a `.deb` or `.msi` install moves to the default
user prefix. On Windows the running `.exe` is renamed to `nexus_cli.exe.old` first, restored if the
installer fails and removed by a later `update`. Set `NEXUS_API_INSTALLER` to a local path or a URL
to run another installer.

## Install

No clone needed. The installers fetch from GitHub, detect the distro (Linux) or winget (Windows),
install any missing tool (curl or wget, tar, a C toolchain and Rust for source builds), and keep
`~/.nexus_api` untouched on uninstall.

```bash
# Linux: latest release
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash
# a specific release, or the latest commit of a branch (no release needed)
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -r v0.0.5
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -m
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --feat/mybranch
```

```powershell
# Windows: latest release
irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
# a branch, with a piped script (parameters become environment variables)
$env:NEXUS_API_BRANCH = 'feat/mybranch'; irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
# or with a script block and real parameters: -r, -m, -b, -p, -u, -c, -x
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1))) -m
```

Options, short first: `-r`/`--release <tag>`, `-m`/`--main`, `-b`/`--branch <name>` (or `--<type>/<name>`),
`-p`/`--prefix <dir>` (default `~/.local`), `-u`/`--update`, `-c`/`--check`, `-x`/`--uninstall`,
`-v`/`--verbose`, `-h`/`--help`. In PowerShell: `-r`/`-Release`, `-m`/`-Main`, `-b`/`-Branch`, `-p`/`-Prefix`,
`-u`/`-Update`, `-c`/`-Check`, `-x`/`-Uninstall`. Releases ship a
prebuilt binary for x86_64 glibc Linux and x86_64 Windows, checked against `SHA256SUMS`; any other
platform (aarch64, Alpine) and every branch install builds from source with cargo.

**Earlier installs.** Before placing the new binary, both installers find every earlier `nexus_cli`
(this prefix, `/usr/local/bin` from the tarball, the `.deb`, `~/.cargo/bin`, the `.msi`, Program
Files, anything on `PATH`), log its kind and version, and remove it. Nothing is removed if the
download or build fails. An `.msi` or `.deb` needs root: the installer uses `sudo` or one UAC prompt.
`-x` (`--uninstall`) removes every install found too. `~/.nexus_api` is never touched.

**Update.** Re-run the installer with `-u` (`--update`, or `NEXUS_API_UPDATE=1` when piped):
it installs the latest release only when it is newer than what is installed, and prints
`Already up to date` otherwise.

```bash
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -u
```

```powershell
$env:NEXUS_API_UPDATE = '1'; irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
```

**Check.** `-c` (`--check`, or `NEXUS_API_CHECK=1` when piped) shows the installed and latest
versions and changes nothing. It combines with `-p` and a source option, not with
`-x`.

```bash
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -c
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1))) -c
```

`-u` is for releases. A branch build reports the version it forked from, so re-run with
`-m` to rebuild a branch.

## Version

The `VERSION` file is the only source of the version. `build.rs` exports it to the code and
`Cargo.toml` has no `version`. Packaging tools take it explicitly:
`cargo deb -p nexus-cli --deb-version "$(cat VERSION)"`.

## Releases

1. Change `VERSION` in a branch and merge the pull request into `main`.
2. Tag the merge commit: `git tag -a "v$(cat VERSION)" -m "v$(cat VERSION)"` and push the tag.
3. The `Release` workflow checks that the tag equals `v<VERSION>` and that the tagged commit is on
   `main`, then builds for `x86_64-unknown-linux-gnu` (`.deb` and `.tar.gz` with `install.sh`) and
   `x86_64-pc-windows-msvc` (`.msi` and `.zip`), and publishes them with `SHA256SUMS` to a GitHub
   Release with generated notes.

Local checks: `cargo build --release --locked && cargo deb --no-build --deb-version "$(cat VERSION)"`.
