//! What both Nexus programs share: logger, filesystem paths, runtime constants and the version.

pub mod logger;
pub mod paths;
pub mod runtime;

/// Program version, read from the repository's `VERSION` file at build time.
pub const VERSION: &str = env!("PROGRAM_VERSION");
