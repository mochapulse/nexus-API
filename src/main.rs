//! Entry point: orchestration and routing only.

mod cli;
mod config;
mod shared;

use clap::Parser;

/// Program version, read from the repository's `VERSION` file at build time.
const VERSION: &str = env!("PROGRAM_VERSION");

fn main() -> std::process::ExitCode {
    // clap prints the version, help and usage errors itself and exits.
    cli::run(cli::Cli::parse())
}
