//! Entry point of the API server: options and startup only.

mod app;
mod server;

use std::{net::SocketAddr, process::ExitCode};

use clap::{ArgAction, Parser};
use common::{VERSION, logger};

/// Parsed command line of `nexus_api`.
#[derive(Debug, Parser)]
#[command(
    name = env!("CARGO_PKG_NAME"),
    bin_name = "nexus_api",
    version = VERSION,
    about,
    disable_version_flag = true
)]
struct Cli {
    /// Address and port to listen on
    #[arg(
        short,
        long,
        env = "NEXUS_API_BIND",
        value_name = "IP:PORT",
        default_value = "127.0.0.1:47103"
    )]
    bind: SocketAddr,

    /// Print the version
    #[arg(
        short = 'v',
        long = "version",
        visible_short_alias = 'V',
        action = ArgAction::Version
    )]
    version_flag: Option<bool>,
}

fn main() -> ExitCode {
    // clap prints the version, help and usage errors itself and exits.
    let cli = Cli::parse();
    logger::init_with(tracing::Level::INFO);
    match server::serve(cli.bind) {
        Ok(()) => ExitCode::SUCCESS,
        Err(err) => {
            tracing::error!("cannot serve on {}: {err}", cli.bind);
            ExitCode::FAILURE
        }
    }
}
