//! Integration tests of the `version` command.

use std::process::Command;

#[test]
fn version_command_is_declared_and_reports_it_is_not_implemented() {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    let out = Command::new(env!("CARGO_BIN_EXE_nexus_api"))
        .arg("version")
        .env("NEXUS_API_HOME", &home)
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1")
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(1));
    assert_eq!(out.stdout, Vec::<u8>::new());
    let stderr = String::from_utf8(out.stderr).unwrap();
    assert!(
        stderr.contains("the `version` command is not implemented yet"),
        "{stderr}"
    );
    assert!(!home.exists());
}
