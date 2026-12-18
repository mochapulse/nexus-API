# nexus-API

Rust rewrite of the Nexus API. This stage only holds the project skeleton: logger, program home,
`VERSION` wiring, CI, and release packaging. There is no API behavior yet.

## Requirements

Rust 1.87 or newer (edition 2024).

## Build, run, test

```bash
cargo build
NEXUS_API_HOME="$(mktemp -d)" cargo run          # logs a "started" line on stderr
cargo run -- --version                           # prints "nexus-api <VERSION>"
cargo fmt --check
cargo clippy --all-targets --locked -- -D warnings
cargo test --locked
```

Program data lives in `~/.nexus_api` (`db/`, `cache/`, `logs/`), created at startup. Set
`NEXUS_API_HOME` to use another directory; do so for every test and manual run until the program
is production-ready. Logs go to stderr as `[YYYY-MM-DD HH:MM:SS.mmm] LEVEL target message`;
`NO_COLOR` turns colors off and `FORCE_COLOR` forces them on.

## Install

No clone needed. The installers fetch from GitHub, detect the distro (Linux) or winget (Windows),
install any missing tool (curl or wget, tar, a C toolchain and Rust for source builds), and keep
`~/.nexus_api` untouched on uninstall.

```bash
# Linux: latest release
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash
# a specific release, or the latest commit of a branch (no release needed)
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --release v0.0.1
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --main
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --feat/mybranch
```

```powershell
# Windows: latest release
irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
# a branch, with a piped script (parameters become environment variables)
$env:NEXUS_API_BRANCH = 'feat/mybranch'; irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
# or with a script block and real parameters: -Release, -Main, -Branch, -Prefix, -Update, -Uninstall
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1))) -Main
```

Linux options: `--release <tag>`, `--main`, `--<type>/<name>` or `--branch <name>`,
`--prefix <dir>` (default `~/.local`), `--update`, `--uninstall`, `--verbose`, `--help`. Releases ship a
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
curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --update
```

```powershell
$env:NEXUS_API_UPDATE = '1'; irm https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1 | iex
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
