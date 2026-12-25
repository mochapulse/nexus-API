# deploy

## Module architecture

`install/install.sh` (Linux) and `install/install.ps1` (Windows) are self-contained installers run
straight from GitHub (`curl ... | bash`, `irm ... | iex`); nothing is cloned. Each file inlines the
drbe-stack logger format. They install the `nexus_api` binary from a GitHub Release asset, or build
it from the source archive of a branch or of a tag when no matching asset exists.

## 2026-12-18 — Installers
Branch: feat/install-scripts (from main)
Plan revision: 1
Implementation authorization: approved for revision 1 (user request, 2026-12-18)

### Goal and scope
Reference: `~/GIT/UNAL/codeanvil-gcpds/install.{sh,ps1}`. In scope: the two installers, their tests
(Docker distro matrix, GitHub Actions job), README section. Out of scope: services/systemd, any
API behavior, porting the logger into the stack skill (follow-up).

### Specs
- S1. `install/install.sh` with no flag installs the latest GitHub Release. `--main` installs the
  latest commit of `main`; `--feat/mybranch` (any `--<name>` containing `/`) and `--branch <name>`
  install the latest commit of that branch. No release or tag is needed for branches.
- S2. `--release <tag>` installs that release. `--prefix <dir>`, `--uninstall`, `--help` exist.
- S3. No clone: the file works piped (`curl -fsSL <raw url> | bash -s -- --main`).
- S4. Linux: detect the distro (`/etc/os-release` ID and ID_LIKE) and the package manager (apt,
  dnf, yum, zypper, pacman, apk); install what is missing (curl or wget, tar, CA certificates, and
  for source builds a C toolchain and rustup/cargo) without assuming any of them.
- S5. Windows: `install.ps1 -Main | -Branch <b> | -Release <tag> | -Prefix | -Uninstall`, also
  usable with `irm | iex` through `$env:NEXUS_API_BRANCH`/`NEXUS_API_RELEASE`. Detect winget and
  install it when missing; detect curl and wget and install what is missing; install rustup and the
  MSVC build tools for source builds.
- S6. Both installers use the drbe-stack logger format on stderr:
  `[YYYY-MM-DD HH:MM:SS.mmm] LEVEL name.func message`, `America/Bogota` with UTC fallback, `NO_COLOR`
  off, `FORCE_COLOR` on, colors only on a terminal otherwise; Windows colors work in PowerShell 5.1
  and 7.
- S7. A release install verifies the asset against `SHA256SUMS`. Re-running upgrades in place.

### Assumptions
- A1. Release assets exist only for x86_64 Linux (glibc) and x86_64 Windows. Other arch/libc
  (aarch64, musl/Alpine) build from the tag's source archive.
- A2. Default prefix: `~/.local` (Linux, binary in `bin/`), `%LOCALAPPDATA%\nexus_api` (Windows,
  added to the user PATH). No root needed except to install system packages.
- A3. The user asked for `deploy/`; revised twice (2026-12-18): first `cmd/`, then the layout the user chose: `install/` holds the curl/irm scripts and `packaging/` holds the release packaging sources CI builds from (`packaging/linux/install.sh`, `packaging/windows/nexus_api.wxs`). The stack skill was rewritten to match.

### Task checklist
- [x] T1 — `install/install.sh`. Verify: shellcheck; Docker matrix (debian, ubuntu, fedora, alpine,
      archlinux) for `--release`, `--main`, `--uninstall`; logger format and color switches.
- [x] T2 — `install/install.ps1`. Verify: parses under pwsh; logger output; real run on
      `windows-latest` in CI (release and branch).
- [x] T3 — CI job for both installers and README section. Verify: green run on the branch.

### Log
L1 (user, 2026-12-18): "Primero crea algo. un install.sh y otro install.ps1 parecido al de
GIT/UNAL/codeanvil-gcpds que no se necesite clonar. Es un deploy desde github con curl y con irm
iex. Que tenga flags para escoger release, o para escoger rama (último commit de esa rama), para
hacer pruebas sin trigger de release obligatorio. Ejemplo: deploy/install.sh (por defecto útima
release de main); deploy/install.sh --main (no necesario release, lo último de main)
--feat/mybranch (no necesario release, lo último de main). Los install.sh debe de tener detectores
de distro linux, en cas de linux, y su detector de wget en caso de windows. Innstalar winget si no
está, instalar curl wget corgo, etc. (Buscar paquetes agnóstico a lo que haya). El logger de los
installers que sea igual al logger de drbe-stack pero para .sh y .ps1 (revisa qué se necesita para
que aparezca colorido en pshell)"

### Evidence (2026-12-18)
- T1: `shellcheck` clean. Docker matrix, piped through `cat | bash`: debian-slim, fedora, archlinux,
  opensuse tumbleweed (release: install, re-run upgrade, uninstall); ubuntu `--main` (source
  build); alpine (musl, no prebuilt asset: source build from the tag, found that rustc needs the C
  toolchain first and reordered). wget-only Debian works; unknown branch, unknown flag and `sh`
  instead of bash give clear errors; no ANSI when stderr is not a terminal; `FORCE_COLOR` colors.
- T2: parses under pwsh 7; logger and uninstall run under pwsh on Linux. Real runs on
  `windows-latest`: Windows PowerShell 5.1 release install, pwsh source build of this branch,
  `iex` with env vars, uninstall.
- T3: CI jobs `installer (linux)` and `installer (windows)` green on `feat/install-scripts` via
  `workflow_dispatch` (no PR opened). First run failed with HTTP 403: the unauthenticated GitHub API
  is rate limited on shared runners, so the latest release is resolved from the
  `/releases/latest` redirect (API only as fallback).
- Windows color: `Write-Host -ForegroundColor` needs no setup in 5.1 and 7; ANSI would need
  ENABLE_VIRTUAL_TERMINAL_PROCESSING on conhost. Not seen on a real console (CI logs have no colors).
- Not verified: winget installation, MSVC Build Tools and rustup installation (the runner already
  has them); wget on Windows; non-x86_64 hosts.

## 2026-12-18 — Installers: previous versions and update (Plan revision 2)

Branch `feat/install-update`, from `main` at `v0.0.2`. Delivery: one PR. Risk: item 5 (installers).

### Specs
- S8. "rastrear versiones anteriores de nexus-API y desinstalarlas antes de instalar la nueva": before
  placing the new binary, both installers find every earlier `nexus_api` install and remove it, logging
  each one with its kind, path and version. A download or build failure leaves the old install intact
  (removal runs after the new binary is verified and ready, immediately before it is copied).
- S9. "una manera de actualizar la versión": `--update` / `-Update` (and `NEXUS_API_UPDATE=1` on
  Windows) compares the installed version with the target release. Equal: "already up to date", exit 0.
  Newer available: replace it. Installed newer than the target: nothing to do. Not installed: install.
- S10. `~/.nexus_api` (data) is never removed.

### Assumptions
- A4. "Previous versions" means earlier Rust `nexus_api` installs: our own prefix, `/usr/local/bin`
  (tarball `install.sh`), the `.deb` (`nexus-api`), `~/.cargo/bin`, and any `nexus_api` on `PATH` on
  Linux; the `.msi` (`nexus-api` in the Uninstall registry, per-machine), `%ProgramFiles%\nexus-api`,
  `~\.cargo\bin` and `PATH` on Windows. The legacy Python project is out of scope.
- A5. `--update` applies to releases only. A branch build reports the same `VERSION` as the release it
  forked from, so versions cannot tell it is stale; re-run with `--main` to rebuild a branch.
- A6. Removing a system-wide install needs root (Linux) or elevation (Windows `.msi`); the installer
  uses `sudo` or one UAC prompt, and warns instead of failing when it cannot.

### Tasks
- [x] T4 — `install/install.sh`: `find_installs`, `remove_previous`, `--update`. Verify: shellcheck;
  Docker: `.deb` v0.0.1 then installer; tarball in `/usr/local`; `--release v0.0.1` then `--update`.
- [x] T5 — `install/install.ps1`: same, plus `.msi` removal. Verify: pwsh parse; CI on windows-latest
  installs the v0.0.1 `.msi`, then the installer removes it.
- [x] T6 — CI steps for both, README (Update and Previous versions). Verify: green run on the branch.

### Log
- L1 (2026-12-18, verbatim): "Me faltó algo, rastrear versiones anteriores de nexus-API y desinstalarlas
  antes de instalar la nueva, y una manera de actualizar la versión"

### Evidence (2026-12-18, revision 2)
- T4: shellcheck clean (docker koalaman/shellcheck). Debian container with the v0.0.1 `.deb` plus the v0.0.1
  tarball in `/usr/local`: `--update` removed both, installed 0.0.2 in `~/.local/bin`; second `--update`
  printed "Already up to date (0.0.2)"; `--release v0.0.1` then `--update` went 0.0.1 -> 0.0.2;
  `--update --main` failed with a clear error; `--uninstall` left no `nexus_api` on PATH.
  Bug found and fixed: `find_installs | head -n 1` under `pipefail` killed the script silently.
- T5: pwsh parse 0 errors. CI on windows-latest installed the real v0.0.1 `.msi` (first time an `.msi`
  was installed) and the installer removed it: "Removing earlier nexus-api 0.0.1 (msi)", "Removed the
  .msi install", "Updating 0.0.1 -> 0.0.2"; second run "Already up to date (0.0.2)"; PowerShell 5.1
  piped `iex` with `NEXUS_API_RELEASE` then `NEXUS_API_UPDATE=1` updated 0.0.1 -> 0.0.2.
- T6: CI run on `feat/install-update`: installer (linux), installer (windows), check (ubuntu),
  check (windows) all success. First run failed only because the step captured stdout and the logger
  writes to stderr.
- Not verified in revision 2 CI: UAC elevation path (the runner is already admin), `cargo uninstall` path,
  rpm installs, macOS. Verified afterwards on a real machine, see Closure.
- Behavior to know: installing with a different `--prefix` removes an install in another prefix that is
  on PATH (S8 as specified).

### Closure (2026-12-18)
Plan closed. Merged: PR #8 (`feat/install-scripts`, installers, `packaging/` layout, v0.0.2) and PR #9
(`feat/install-update`, earlier installs and `--update`). Release v0.0.2 published. Both branches deleted.
- Real Windows 10/11 machine, Windows PowerShell 5.1, installer taken from `main`:
  - `irm | iex` installed v0.0.2 (checksum verified, PATH entry added, `nexus-api 0.0.2`).
  - `NEXUS_API_UPDATE=1` printed "Already up to date (0.0.2)".
  - With the v0.0.2 `.msi` also installed: from an elevated terminal "Removing earlier nexus-api 0.0.2
    (msi)" then "Removed the .msi install"; from a normal terminal the "needs administrator rights;
    accept the UAC prompt" message, the UAC prompt, then "Removed the .msi install". Afterwards: no
    registry entry, no `C:\Program Files\nexus-api`, no machine PATH entry, the `AppData` install intact.
- Still not verified: console colors on a real Windows console (answer pending), `cargo uninstall`,
  rpm-based installs of earlier versions, macOS, non-x86_64 hosts, winget and MSVC Build Tools installs.
- Open items: add the shell and PowerShell logger to the drbe-stack skill; add `description` and `authors`
  to the skill's `Cargo.toml` asset; upstream the skill changes to the template repo; decide whether
  `odd/` is committed.
- L5 (2026-12-24, verbatim): "0.0.0.0 para la API"
- Revision 4: the API listens on every interface.
