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
