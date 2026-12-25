//! Command line: argument definitions and dispatch.

mod status;
mod update;

use std::process::ExitCode;

use clap::{ArgAction, Args, CommandFactory, Parser, Subcommand};

use common::logger;

use crate::VERSION;

/// Top-level help. The command list is written by hand because clap puts the long name first; the
/// help test pins it.
const HELP_TEMPLATE: &str = "\
{about}

{usage-heading} {usage}

Commands:
  -s, version  Show the status of this binary
  -u, update   Update this binary by running the installer [alias: upgrade]
      help     Print this message or the help of the given subcommand(s)

Options:
{options}
";

/// Parsed command line of `nexus_cli`.
#[derive(Debug, Parser)]
#[command(
    name = env!("CARGO_PKG_NAME"),
    bin_name = "nexus_cli",
    version = VERSION,
    about,
    disable_version_flag = true,
    help_template = HELP_TEMPLATE
)]
pub struct Cli {
    /// Print the version
    #[arg(
        short = 'v',
        long = "version",
        visible_short_alias = 'V',
        action = ArgAction::Version
    )]
    version_flag: Option<bool>,

    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Debug, Subcommand)]
enum Command {
    /// Show the status of this binary
    #[command(short_flag = 's', override_usage = "nexus_cli -s")]
    Version,
    /// Update this binary by running the installer
    #[command(
        short_flag = 'u',
        visible_alias = "upgrade",
        override_usage = "nexus_cli -u [OPTIONS]"
    )]
    Update(UpdateArgs),
}

/// Flags of `update`. At most one source (`--release`, `--main`, `--branch`) may be given.
#[derive(Debug, Args)]
pub struct UpdateArgs {
    /// Show the installed and latest versions without installing
    #[arg(short = 'c', long)]
    pub check: bool,

    /// Install the release with this tag
    #[arg(short = 'r', long, value_name = "TAG", group = "source")]
    pub release: Option<String>,

    /// Build and install the latest commit of main
    #[arg(short = 'm', long, group = "source")]
    pub main: bool,

    /// Build and install the latest commit of a branch
    #[arg(short = 'b', long, value_name = "NAME", group = "source")]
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
