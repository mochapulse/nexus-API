//! The `version` command: status of this binary.

use std::process::ExitCode;

/// Stub until the status report exists.
pub fn run() -> ExitCode {
    tracing::error!("the `version` command is not implemented yet");
    ExitCode::FAILURE
}
