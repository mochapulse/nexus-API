# Pending work

Compiled on 2026-12-24 from the five plans in `odd/nexus-api/` and the state of the repository. Each entry
names its source. No branch, stash, pull request or issue holds unmerged work.

## Resume here
- State: `main` is clean; the latest release is v0.0.6. Only `main` and `archive/legacy-main` exist.
- Next: approve revision 4 of `deploy/2026-12-24_16-48_auto-cd.md` (CD through ntfy), then start at its T1:
  does `gh attestation verify` work without a login?
- To confirm in that plan: the host is Linux x86_64 with systemd and has no public port; no Cloudflare.
- Its S13 (bounded shutdown) is already done (v0.0.6): drop it from that plan's T3.
- Before any route beyond `health`: authentication (P4). The server listens on every interface.

## 2. Planned, waiting for approval
| ID | Work | Source |
|---|---|---|
| P3 | Automatic CD through ntfy (revision 4, tasks T1-T5). T2 needs the owner to enable immutable releases and protect `main`. | CD plan |

## 3. Not planned yet
| ID | Work | Source |
|---|---|---|
| P4 | API authentication. Required before any route beyond `health`. | API plan A1 |
| P5 | `nexus_cli init --service`: install the server as a systemd service. Overlaps the CD host script (P3, T3). | CLI plan, front 2 |
| P6 | CLI commands that use the API, and their routes. Legacy: `config`, `wol`, `health`, `poweroff`, `sleep`, `mc-server`. | CLI plan, front 3 |
| P7 | UI subsystem. | CLI plan |
| P8 | Reaching the API from outside the host's network (domain, tunnel or other). Postponed: no Cloudflare. | CD plan |
| P9 | Deleting legacy installations, once there is a stable version. | API plan L4 |

## 4. Minor, unchecked
| ID | Work | Source |
|---|---|---|
| P19 | `update` takes `--prefix` from the resolved executable path: a symlinked `bin` may target another prefix. | v0.0.6 plan |

## 5. Never verified
| ID | What | Source |
|---|---|---|
| P13 | An update that changes the version, on the owner's machines. | CLI plan |
| P14 | Updating an `.msi` install on a real Windows machine. | CLI plan |
| P15 | Console colors on a real Windows console; `cargo uninstall` and rpm earlier installs; winget, MSVC Build Tools and rustup installation; macOS and non-x86_64. | installers plan |
| P16 | Reaching the API from another machine. | API plan T5 |

## 6. Stack skill
| ID | Work | Source |
|---|---|---|
| P17 | Add the shell and PowerShell loggers to `drbe-stack`; add `description` and `authors` to its Rust `Cargo.toml` asset. | bootstrap and installers plans |
| P18 | Upstream the skill changes to the template repository (not checked from here). | bootstrap plan A7 |

## Closed since it was written down
- Replacing the legacy `main` (`archive/legacy-main` holds it) and the `feat/project-init` workflow trigger.
- Committing `odd/`; `description` and `authors` in this repository's crates.
- The tag release path, and installing the `.deb` and `.msi` (CI does it).
- The GLIBC warning and the DEBUG line on `update` (v0.0.4).
- Bounded server shutdown, the three `nexus_cli` defects (P10-P12) and the release of `0.0.0.0` (v0.0.6).
