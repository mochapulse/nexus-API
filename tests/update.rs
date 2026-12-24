//! Integration tests of the `update` command.
//!
//! Every run sets `NEXUS_API_INSTALLER`, so neither the network nor the real installer is used.

use std::{path::Path, process::Command};

/// Command running `binary` with a controlled environment and the given installer.
fn nexus_api(binary: &Path, args: &[&str], dir: &Path, installer: &str) -> Command {
    let mut cmd = Command::new(binary);
    cmd.args(args)
        .env("NEXUS_API_HOME", dir.join("home"))
        .env("NEXUS_API_INSTALLER", installer)
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1");
    cmd
}

fn built_binary() -> &'static Path {
    Path::new(env!("CARGO_BIN_EXE_nexus_api"))
}

#[test]
fn a_missing_local_installer_is_an_error() {
    let tmp = tempfile::tempdir().unwrap();
    let missing = tmp.path().join("missing-installer");
    let out = nexus_api(
        built_binary(),
        &["update"],
        tmp.path(),
        missing.to_str().unwrap(),
    )
    .output()
    .unwrap();
    assert_eq!(out.status.code(), Some(1));
    assert_eq!(out.stdout, Vec::<u8>::new());
    let stderr = String::from_utf8(out.stderr).unwrap();
    assert!(stderr.contains("installer not found"), "{stderr}");
    assert!(!tmp.path().join("home").exists());
}

#[test]
fn force_color_adds_ansi_codes_to_the_log_line() {
    let tmp = tempfile::tempdir().unwrap();
    let missing = tmp.path().join("missing-installer");
    let out = nexus_api(
        built_binary(),
        &["update"],
        tmp.path(),
        missing.to_str().unwrap(),
    )
    .env_remove("NO_COLOR")
    .env("FORCE_COLOR", "1")
    .output()
    .unwrap();
    assert!(String::from_utf8(out.stderr).unwrap().contains("\x1b["));
}

#[cfg(unix)]
mod unix {
    use std::{
        fs,
        path::PathBuf,
        process::{Command, Output},
    };

    use super::{built_binary, nexus_api};

    /// Fake installer: records its arguments and environment, then exits with `FAKE_EXIT`.
    const FAKE: &str = r#"
printf '%s\n' "$@" > "$RECORD"
env | grep -E '^NEXUS_API_(UPDATE|CHECK|UNINSTALL|BRANCH|RELEASE)=' > "$RECORD.env" || true
exit "${FAKE_EXIT:-0}"
"#;

    struct Fixture {
        tmp: tempfile::TempDir,
        /// A copy of the binary installed as `<prefix>/bin/nexus_api`.
        binary: PathBuf,
        prefix: PathBuf,
        installer: PathBuf,
    }

    impl Fixture {
        fn new() -> Self {
            let tmp = tempfile::tempdir().unwrap();
            let root = tmp.path().canonicalize().unwrap();
            let prefix = root.join("my prefix");
            let bin = prefix.join("bin");
            fs::create_dir_all(&bin).unwrap();
            let binary = bin.join("nexus_api");
            // `cp` keeps this process from holding a write handle on the file it executes.
            let copied = Command::new("cp")
                .arg(built_binary())
                .arg(&binary)
                .status()
                .unwrap();
            assert!(copied.success());
            let installer = root.join("fake-install.sh");
            fs::write(&installer, FAKE).unwrap();
            Self {
                tmp,
                binary,
                prefix,
                installer,
            }
        }

        fn record(&self) -> PathBuf {
            self.tmp.path().join("record")
        }

        fn run(&self, args: &[&str], installer: &str, exit: &str) -> Output {
            nexus_api(&self.binary, args, self.tmp.path(), installer)
                .env("RECORD", self.record())
                .env("FAKE_EXIT", exit)
                .env("NEXUS_API_UNINSTALL", "1")
                .env("NEXUS_API_UPDATE", "1")
                .env("NEXUS_API_CHECK", "1")
                .env("NEXUS_API_BRANCH", "leftover")
                .env("NEXUS_API_RELEASE", "v0.0.0")
                .output()
                .unwrap()
        }

        fn recorded(&self) -> Vec<String> {
            fs::read_to_string(self.record())
                .unwrap()
                .lines()
                .map(str::to_owned)
                .collect()
        }

        /// The expected arguments: `args` followed by the prefix derived from the binary.
        fn with_prefix(&self, args: &[&str]) -> Vec<String> {
            let mut all: Vec<String> = args.iter().map(|a| (*a).to_owned()).collect();
            all.push("--prefix".to_owned());
            all.push(self.prefix.to_str().unwrap().to_owned());
            all
        }
    }

    #[test]
    fn every_spelling_forwards_its_arguments_and_the_derived_prefix() {
        let fixture = Fixture::new();
        let installer = fixture.installer.to_str().unwrap();
        let cases: [(&[&str], &[&str]); 8] = [
            (&["update"], &["--update"]),
            (&["upgrade"], &["--update"]),
            (&["update", "--check"], &["--check"]),
            (&["update", "--release", "v0.0.2"], &["--release", "v0.0.2"]),
            (&["update", "--main"], &["--main"]),
            (&["upgrade", "--branch", "feat/x"], &["--branch", "feat/x"]),
            (&["update", "--check", "--main"], &["--check", "--main"]),
            (
                &["update", "--branch", "a b;$(false)'"],
                &["--branch", "a b;$(false)'"],
            ),
        ];
        for (args, expected) in cases {
            let out = fixture.run(args, installer, "0");
            assert_eq!(out.status.code(), Some(0), "{args:?}: {out:?}");
            assert_eq!(
                fixture.recorded(),
                fixture.with_prefix(expected),
                "{args:?}"
            );
            let env = fs::read_to_string(fixture.record().with_extension("env")).unwrap();
            assert_eq!(env, "", "{args:?}: installer variables must not leak");
        }
        assert!(!fixture.tmp.path().join("home").exists());
    }

    #[test]
    fn the_exit_code_of_the_installer_is_returned() {
        let fixture = Fixture::new();
        let installer = fixture.installer.to_str().unwrap();
        let out = fixture.run(&["update"], installer, "7");
        assert_eq!(out.status.code(), Some(7), "{out:?}");
    }

    #[test]
    fn a_binary_outside_a_bin_directory_passes_no_prefix() {
        let fixture = Fixture::new();
        let binary = fixture.tmp.path().join("nexus_api");
        fs::rename(&fixture.binary, &binary).unwrap();
        let fixture = Fixture { binary, ..fixture };
        let out = fixture.run(&["update"], fixture.installer.to_str().unwrap(), "0");
        assert_eq!(out.status.code(), Some(0), "{out:?}");
        assert_eq!(fixture.recorded(), ["--update"]);
    }

    #[test]
    fn a_url_installer_is_piped_from_curl_to_bash() {
        let fixture = Fixture::new();
        let url = format!("file://{}", fixture.installer.display()).replace(' ', "%20");
        let out = fixture.run(&["update", "--check"], &url, "3");
        assert_eq!(out.status.code(), Some(3), "{out:?}");
        assert_eq!(fixture.recorded(), fixture.with_prefix(&["--check"]));
    }

    #[test]
    fn a_failed_download_is_not_reported_as_success() {
        let fixture = Fixture::new();
        let url = format!("file://{}", fixture.tmp.path().join("nothing").display());
        let out = fixture.run(&["update"], &url, "0");
        assert!(!out.status.success(), "{out:?}");
        assert!(!fixture.record().exists());
    }

    #[test]
    fn short_flags_reach_the_installer_in_their_long_form() {
        for (args, expected) in [
            (&["-u"][..], &["--update"][..]),
            (&["-u", "-c"], &["--check"]),
            (&["-u", "-r", "v0.0.2"], &["--release", "v0.0.2"]),
            (&["-u", "-m"], &["--main"]),
            (&["-u", "-b", "feat/x"], &["--branch", "feat/x"]),
        ] {
            let fixture = Fixture::new();
            let installer = fixture.installer.to_str().unwrap();
            let out = fixture.run(args, installer, "0");
            assert_eq!(out.status.code(), Some(0), "{args:?}");
            assert_eq!(out.stderr, Vec::<u8>::new(), "{args:?}");
            assert_eq!(
                fixture.recorded(),
                fixture.with_prefix(expected),
                "{args:?}"
            );
        }
    }
}
