//! Integration tests of the `version` command.

use std::{fs, path::Path, process::Command};

#[test]
fn version_command_prints_the_status_and_creates_nothing() {
    let tmp = tempfile::tempdir().unwrap();
    let home = tmp.path().join("home");
    let out = Command::new(env!("CARGO_BIN_EXE_nexus_cli"))
        .arg("version")
        .current_dir(tmp.path())
        .env("NEXUS_API_HOME", &home)
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1")
        .output()
        .unwrap();
    assert_eq!(out.status.code(), Some(0));
    assert_eq!(String::from_utf8(out.stderr).unwrap(), "");

    let stdout = String::from_utf8(out.stdout).unwrap();
    let lines: Vec<&str> = stdout.lines().collect();
    assert_eq!(lines.len(), 5, "{stdout}");

    let version =
        fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../VERSION")).unwrap();
    assert_eq!(lines[0], format!("nexus-cli {}", version.trim()));

    let exe = lines[1].strip_prefix("executable: ").expect(&stdout);
    assert_eq!(
        fs::canonicalize(exe).unwrap(),
        fs::canonicalize(env!("CARGO_BIN_EXE_nexus_cli")).unwrap()
    );
    // A build under `target/` is none of the known install locations.
    assert_eq!(lines[2], "installed: unknown");
    let target = lines[3].strip_prefix("target: ").expect(&stdout);
    assert!(target.starts_with(std::env::consts::ARCH), "{target}");
    let data_home = lines[4].strip_prefix("data home: ").expect(&stdout);
    assert_eq!(Path::new(data_home), home);

    assert_eq!(
        fs::read_dir(tmp.path()).unwrap().count(),
        0,
        "`version` must create nothing"
    );
}
