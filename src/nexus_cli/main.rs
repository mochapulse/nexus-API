//! Entry point of the command line: orchestration and routing only.

mod cli;

use clap::Parser;
use common::VERSION;

fn main() -> std::process::ExitCode {
    // clap prints the version, help and usage errors itself and exits.
    cli::run(cli::Cli::parse())
}
