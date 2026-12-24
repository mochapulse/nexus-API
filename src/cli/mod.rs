//! Command line: argument definitions and dispatch.

mod status;
mod update;

use std::process::ExitCode;

use clap::{ArgAction, Args, CommandFactory, Parser, Subcommand};

use crate::{VERSION, config::logger};

/// Parsed command line of `nexus_api`.
#[derive(Debug, Parser)]
#[command(
    name = env!("CARGO_PKG_NAME"),
    bin_name = "nexus_api",
    version = VERSION,
    about,
    disable_version_flag = true
)]
pub struct Cli {
    /// Print the version
    #[arg(
        short = 'V',
        long = "version",
        visible_short_alias = 'v',
        action = ArgAction::Version
    )]
    version_flag: Option<bool>,

    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// Show the status of this binary
    Version,
    /// Update this binary by running the installer
    #[command(visible_alias = "upgrade")]
    Update(UpdateArgs),
}

/// Flags of `update`. At most one source (`--release`, `--main`, `--branch`) may be given.
#[derive(Debug, Args)]
pub struct UpdateArgs {
    /// Show the installed and latest versions without installing
    #[arg(long)]
    pub check: bool,

    /// Install the release with this tag
    #[arg(long, value_name = "TAG", group = "source")]
    pub release: Option<String>,

    /// Build and install the latest commit of main
    #[arg(long, group = "source")]
    pub main: bool,

    /// Build and install the latest commit of a branch
    #[arg(long, value_name = "NAME", group = "source")]
    pub branch: Option<String>,
}

/// Run the parsed command line; without a command, print the help.
pub fn run(cli: Cli) -> ExitCode {
    let Some(command) = cli.command else {
        return match Cli::command().print_help() {
            Ok(()) => ExitCode::SUCCESS,
            Err(_) => ExitCode::FAILURE,
        };
    };

    logger::init();
    match command {
        Command::Version => status::run(),
        Command::Update(args) => update::run(&args),
    }
}
