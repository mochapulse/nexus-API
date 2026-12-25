# Pending work

Compiled on 2026-12-24 from the five plans in `odd/nexus-api/` and the state of the repository. Each entry
names its source. No branch, stash, pull request or issue holds unmerged work.

## 1. Before the next release
| ID | Work | Source |
|---|---|---|
| P1 | A client with an unfinished request blocks the server's shutdown. It now listens on every interface. | API plan R1, CD plan S13 |
| P2 | Release v0.0.6: the `0.0.0.0` default is on `main` but not released. | API plan T5 |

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

## 4. Minor defects
| ID | Work | Source |
|---|---|---|
| P10 | `-s` reports `installed: unknown` when the install directory is a symlink. | CLI plan R1 |
| P11 | `-s` reports `installed: unknown` without `HOME`. | CLI plan R2 |
| P12 | `-u -c -r <tag>` does not check that the tag exists. | CLI plan R5 |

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
