//! Integration tests of the `update` command.

use std::{path::Path, process::Command};

fn update(args: &[&str], home: &Path) -> Command {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_nexus_api"));
    cmd.args(args)
        .env("NEXUS_API_HOME", home)
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1");
    cmd
}

#[test]
fn every_update_spelling_is_declared_and_reports_it_is_not_implemented() {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    for args in [
        &["update"][..],
        &["upgrade"],
        &["update", "--check"],
        &["update", "--release", "v0.0.2"],
        &["update", "--main"],
        &["upgrade", "--branch", "feat/x"],
        &["update", "--check", "--main"],
    ] {
        let out = update(args, &home).output().unwrap();
        assert_eq!(out.status.code(), Some(1), "{args:?}");
        assert_eq!(out.stdout, Vec::<u8>::new(), "{args:?}");
        let stderr = String::from_utf8(out.stderr).unwrap();
        assert!(
            stderr.contains("the `update` command is not implemented yet"),
            "{args:?}: {stderr}"
        );
    }
    assert!(!home.exists());
}

#[test]
fn force_color_adds_ansi_codes_to_the_log_line() {
    let tmp = tempfile::tempdir().unwrap();
    let out = update(&["update"], &tmp.path().join("h"))
        .env_remove("NO_COLOR")
        .env("FORCE_COLOR", "1")
        .output()
        .unwrap();
    assert!(String::from_utf8(out.stderr).unwrap().contains("\x1b["));
}
