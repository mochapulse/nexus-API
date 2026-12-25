//! Integration tests that run the real binary.

use std::{fs, path::Path, process::Command};

fn run(args: &[&str], home: &Path, extra_env: &[(&str, &str)]) -> std::process::Output {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_nexus_cli"));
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
    fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../VERSION"))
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
        format!("nexus-cli {}\n", version_file())
    );
    assert_eq!(out.stderr, Vec::<u8>::new());
    assert!(!home.exists(), "--version must not create the home");
}

/// Runs the binary inside an empty directory and checks that it left nothing behind.
fn run_clean(args: &[&str]) -> std::process::Output {
    let tmp = tempfile::tempdir().unwrap();
    let out = Command::new(env!("CARGO_BIN_EXE_nexus_cli"))
        .args(args)
        .current_dir(tmp.path())
        .env("NEXUS_API_HOME", tmp.path().join("home"))
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1")
        .output()
        .unwrap();
    assert_eq!(
        fs::read_dir(tmp.path()).unwrap().count(),
        0,
        "{args:?} must create nothing"
    );
    out
}

#[test]
fn every_version_flag_prints_one_line_and_creates_nothing() {
    for flag in ["--version", "-V", "-v"] {
        let out = run_clean(&[flag]);
        assert_eq!(out.status.code(), Some(0), "{flag}");
        assert_eq!(
            String::from_utf8(out.stdout).unwrap(),
            format!("nexus-cli {}\n", version_file()),
            "{flag}"
        );
        assert_eq!(out.stderr, Vec::<u8>::new(), "{flag}");
    }
}

const HELP: &str = "\
Nexus API command line

Usage: nexus_cli [COMMAND]

Commands:
  -s, version  Show the status of this binary
  -u, update   Update this binary by running the installer [alias: upgrade]
      help     Print this message or the help of the given subcommand(s)

Options:
  -v, --version  Print the version [alias: -V]
  -h, --help     Print help
";

#[test]
fn no_arguments_and_help_flags_print_the_help_and_create_nothing() {
    for args in [&[][..], &["--help"], &["-h"], &["help"]] {
        let out = run_clean(args);
        assert_eq!(out.status.code(), Some(0), "{args:?}");
        assert_eq!(String::from_utf8(out.stdout).unwrap(), HELP, "{args:?}");
        assert_eq!(out.stderr, Vec::<u8>::new(), "{args:?}");
    }
}

#[test]
fn invalid_command_lines_exit_with_a_usage_error() {
    for args in [
        &["init"][..],
        &["--nope"],
        &["update", "--release"],
        &["update", "--branch"],
        &["update", "--release", "v1", "--main"],
        &["update", "--release", "v1", "--branch", "b"],
        &["update", "--main", "--branch", "b"],
    ] {
        let out = run_clean(args);
        assert_eq!(out.status.code(), Some(2), "{args:?}");
        assert_eq!(out.stdout, Vec::<u8>::new(), "{args:?}");
        assert!(!out.stderr.is_empty(), "{args:?}");
    }
}

#[test]
fn every_short_form_is_accepted() {
    for args in [&["-s", "-h"][..], &["help", "version"]] {
        let help = String::from_utf8(run_clean(args).stdout).unwrap();
        assert!(help.contains("Usage: nexus_cli -s\n"), "{help}");
    }
    let help = String::from_utf8(run_clean(&["-u", "-h"]).stdout).unwrap();
    assert!(help.contains("Usage: nexus_cli -u [OPTIONS]"), "{help}");
    for args in [
        &["-s"][..],
        &["-u", "--help"],
        &["update", "-c", "-r", "v1", "--help"],
        &["-u", "-c", "-m", "--help"],
        &["-u", "-b", "x", "--help"],
    ] {
        let out = run_clean(args);
        assert_eq!(out.status.code(), Some(0), "{args:?}");
    }
}
