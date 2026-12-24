//! The `update` command: runs the installer.

use std::process::ExitCode;

use super::UpdateArgs;

/// Stub until the installer subprocess exists.
pub fn run(args: &UpdateArgs) -> ExitCode {
    tracing::debug!(
        check = args.check,
        release = ?args.release,
        main = args.main,
        branch = ?args.branch,
        "update arguments"
    );
    tracing::error!("the `update` command is not implemented yet");
    ExitCode::FAILURE
}
