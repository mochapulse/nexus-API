# nexus-API

Rust rewrite of the Nexus API. This stage holds the project skeleton (logger, program home,
`VERSION` wiring, CI, release packaging) and the first commands of `nexus_api`: its version, status
and self-update. There is no API behavior yet.

## `nexus_api` and `nexus-API` are different programs

| Command | Program |
|---|---|
| `nexus_api` (underscore) | This Rust rewrite. It only reports and updates itself for now. |
| `nexus-API` (hyphen) | The legacy Python CLI, installed as a shell alias by its `deploy-cli-linux.sh`. |

Keep the legacy CLI while `wol`, `health`, `poweroff`, `sleep`, `telemetry` and `mc-server` are not
rewritten: it is the only one that has them. The installers here do not remove it.

## Requirements

Rust 1.87 or newer (edition 2024).

## Build, run, test

```bash
cargo build
NEXUS_API_HOME="$(mktemp -d)" cargo run          # prints the help
cargo run -- --version                           # prints "nexus-api <VERSION>"
cargo fmt --check
cargo clippy --all-targets --locked -- -D warnings
cargo test --locked
```

Program data lives in `~/.nexus_api` (`db/`, `cache/`, `logs/`), created by the commands that need
it; none of the commands below does. Set `NEXUS_API_HOME` to use another directory; do so for every
test and manual run until the program is production-ready. Logs go to stderr as `[YYYY-MM-DD HH:MM:SS.mmm] LEVEL target message`;
`NO_COLOR` turns colors off and `FORCE_COLOR` forces them on.

## Commands

| Command | What it does |
| --- | --- |
| `nexus_api` | Prints the help (also `-h`, `--help`, `help`). |
| `nexus_api -v` | Prints one line, `nexus-api <VERSION>` (also `-V`, `--version`). |
| `nexus_api -s` | Prints the status of this binary, offline: version, executable path, how it was installed (user prefix, system package, cargo, unknown), target and data home (also `version`). |
| `nexus_api -u` | Installs the latest release, only when it is newer (also `update`, `upgrade`). |
| `nexus_api -u -c` | Shows the installed and latest versions and installs nothing (`--check`). Combines with a source flag. |
| `nexus_api -u -r <tag>` | Installs that release, even when it is older (`--release`). |
| `nexus_api -u -m` | Builds and installs the latest commit of `main` (`--main`). |
| `nexus_api -u -b <name>` | Builds and installs the latest commit of that branch (`--branch`). |

At most one of `--release`, `--main` and `--branch` may be given.

`update` needs no `curl` or `irm` typed by hand: it runs the [installer](#install) from `main` as a
subprocess (`bash` with `curl` on Linux, Windows PowerShell on Windows) and returns its exit code.
A binary in `<prefix>/bin` is updated in that prefix; a `.deb` or `.msi` install moves to the default
user prefix. On Windows the running `.exe` is renamed to `nexus_api.exe.old` first, restored if the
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
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -r v0.0.1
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

**Earlier installs.** Before placing the new binary, both installers find every earlier `nexus_api`
(this prefix, `/usr/local/bin` from the tarball, the `.deb`, `~/.cargo/bin`, the `.msi`, Program
Files, anything on `PATH`), log its kind and version, and remove it. Nothing is removed if the
download or build fails. An `.msi` or `.deb` needs root: the installer uses `sudo` or one UAC prompt.
`--uninstall` removes every install found too. `~/.nexus_api` is never touched.

**Update.** Re-run the installer with `--update` (`-Update`, or `NEXUS_API_UPDATE=1` when piped):
it installs the latest release only when it is newer than what is installed, and prints
`Already up to date` otherwise.

```bash
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -u
```

```powershell
$env:NEXUS_API_UPDATE = '1'; irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
```

**Check.** `--check` (`-Check`, or `NEXUS_API_CHECK=1` when piped) shows the installed and latest
versions and changes nothing. It combines with `--prefix` and a source option, not with
`--uninstall`.

```bash
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -c
```

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1))) -c
```

`--update` is for releases. A branch build reports the version it forked from, so re-run with
`--main` to rebuild a branch.

## Version

The `VERSION` file is the only source of the version. `build.rs` exports it to the code and
`Cargo.toml` has no `version`. Packaging tools take it explicitly:
`cargo deb --deb-version "$(cat VERSION)"`.

## Releases

1. Change `VERSION` in a branch and merge the pull request into `main`.
2. Tag the merge commit: `git tag -a "v$(cat VERSION)" -m "v$(cat VERSION)"` and push the tag.
3. The `Release` workflow checks that the tag equals `v<VERSION>` and that the tagged commit is on
   `main`, then builds for `x86_64-unknown-linux-gnu` (`.deb` and `.tar.gz` with `install.sh`) and
   `x86_64-pc-windows-msvc` (`.msi` and `.zip`), and publishes them with `SHA256SUMS` to a GitHub
   Release with generated notes.

Local checks: `cargo build --release --locked && cargo deb --no-build --deb-version "$(cat VERSION)"`.
