//! Integration tests that run the real binary.

use std::{fs, path::Path, process::Command};

fn run(args: &[&str], home: &Path, extra_env: &[(&str, &str)]) -> std::process::Output {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_nexus_api"));
    cmd.args(args)
        .env("NEXUS_API_HOME", home)
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1");
    for (key, value) in extra_env {
        cmd.env(key, value);
    }
    cmd.output().unwrap()
}

fn version_file() -> String {
    fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/VERSION"))
        .unwrap()
        .trim()
        .to_owned()
}

#[test]
fn version_flag_prints_the_version_file_and_creates_nothing() {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    let out = run(&["--version"], &home, &[]);
    assert!(out.status.success());
    assert_eq!(
        String::from_utf8(out.stdout).unwrap(),
        format!("nexus-api {}\n", version_file())
    );
    assert_eq!(out.stderr, Vec::<u8>::new());
    assert!(!home.exists(), "--version must not create the home");
}

#[test]
fn start_logs_the_started_line_and_creates_the_home_dirs() {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    let out = run(&[], &home, &[]);
    assert!(out.status.success());
    assert_eq!(out.stdout, Vec::<u8>::new());
    let stderr = String::from_utf8(out.stderr).unwrap();
    let line = stderr.lines().next().unwrap();
    assert!(line.starts_with('['), "{line}");
    assert!(
        line.contains(&format!(
            "] INFO nexus_api nexus-api {} started, home {}",
            version_file(),
            home.display()
        )),
        "{line}"
    );
    for sub in ["db", "cache", "logs"] {
        assert!(home.join(sub).is_dir());
    }
}

#[test]
fn force_color_adds_ansi_codes_to_the_log_line() {
    let tmp = tempfile::tempdir().unwrap();
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_nexus_api"));
    let out = cmd
        .env("NEXUS_API_HOME", tmp.path().join("h"))
        .env_remove("NO_COLOR")
        .env("FORCE_COLOR", "1")
        .output()
        .unwrap();
    assert!(String::from_utf8(out.stderr).unwrap().contains("\x1b["));
}
