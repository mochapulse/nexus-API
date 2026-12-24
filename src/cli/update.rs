//! The `update` command: runs the installer as a subprocess and returns its exit code.
//!
//! `NEXUS_API_INSTALLER` (a local path or a URL) replaces the installer fetched from `main`.

use std::{
    env,
    ffi::{OsStr, OsString},
    fs, io,
    path::{Path, PathBuf},
    process::{Command, ExitCode},
};

use super::UpdateArgs;

const INSTALLER_ENV: &str = "NEXUS_API_INSTALLER";
const UNIX_INSTALLER_URL: &str =
    "https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh";
const WINDOWS_INSTALLER_URL: &str =
    "https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.ps1";

/// Variables `install.ps1` reads as if they were switches; only the command line decides here.
const INSTALLER_SWITCH_ENV: [&str; 5] = [
    "NEXUS_API_UPDATE",
    "NEXUS_API_CHECK",
    "NEXUS_API_UNINSTALL",
    "NEXUS_API_BRANCH",
    "NEXUS_API_RELEASE",
];

/// `pipefail` makes a failed download fail the whole pipe instead of running an empty script.
const PIPE_SCRIPT: &str = r#"set -o pipefail; curl -fsSL "$0" | bash -s -- "$@""#;

/// Family of installer to run.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum Os {
    Unix,
    Windows,
}

impl Os {
    fn current() -> Self {
        if cfg!(windows) {
            Self::Windows
        } else {
            Self::Unix
        }
    }
}

/// Where the installer comes from.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Installer {
    Url(String),
    File(PathBuf),
}

impl Installer {
    fn resolve(os: Os, override_value: Option<OsString>) -> Self {
        let Some(value) = override_value.filter(|v| !v.is_empty()) else {
            let url = match os {
                Os::Unix => UNIX_INSTALLER_URL,
                Os::Windows => WINDOWS_INSTALLER_URL,
            };
            return Self::Url(url.to_owned());
        };
        match value.to_str() {
            Some(url)
                if ["https://", "http://", "file://"]
                    .iter()
                    .any(|scheme| url.starts_with(scheme)) =>
            {
                Self::Url(url.to_owned())
            }
            _ => Self::File(PathBuf::from(value)),
        }
    }
}

/// One installer argument: a flag name written by this program, or a value from the user or system.
#[derive(Debug, Clone, PartialEq, Eq)]
enum Arg {
    Flag(&'static str),
    Value(OsString),
}

impl Arg {
    fn as_os_str(&self) -> &OsStr {
        match self {
            Self::Flag(flag) => OsStr::new(flag),
            Self::Value(value) => value,
        }
    }
}

/// Arguments of the installer: `--update` only when no source was chosen, so that a chosen release
/// or branch is installed even when it is not newer.
fn installer_args(os: Os, args: &UpdateArgs, prefix: Option<&Path>) -> Vec<Arg> {
    let flag = |unix, windows| {
        Arg::Flag(match os {
            Os::Unix => unix,
            Os::Windows => windows,
        })
    };
    let value = |v: &str| Arg::Value(v.into());

    let mut out = Vec::new();
    if args.check {
        out.push(flag("--check", "-Check"));
    }
    if let Some(tag) = &args.release {
        out.extend([flag("--release", "-Release"), value(tag)]);
    } else if args.main {
        out.push(flag("--main", "-Main"));
    } else if let Some(name) = &args.branch {
        out.extend([flag("--branch", "-Branch"), value(name)]);
    } else if !args.check {
        out.push(flag("--update", "-Update"));
    }
    if let Some(prefix) = prefix {
        out.extend([flag("--prefix", "-Prefix"), Arg::Value(prefix.into())]);
    }
    out
}

/// A single-quoted `PowerShell` string. `PowerShell` also closes it at typographic single quotes.
fn powershell_quote(value: &str) -> String {
    let mut out = String::from("'");
    for c in value.chars() {
        if matches!(c, '\'' | '\u{2018}' | '\u{2019}' | '\u{201a}' | '\u{201b}') {
            out.push(c);
        }
        out.push(c);
    }
    out.push('\'');
    out
}

/// The `irm | iex` equivalent that accepts parameters. A script block has no script file, so the
/// installer reports a failure by throwing; the `catch` turns that into exit code 1.
fn powershell_script(url: &str, args: &[Arg]) -> String {
    let mut script = format!(
        "$ErrorActionPreference = 'Stop'; \
         try {{ & ([scriptblock]::Create((Invoke-RestMethod -UseBasicParsing {})))",
        powershell_quote(url)
    );
    for arg in args {
        script.push(' ');
        match arg {
            Arg::Flag(flag) => script.push_str(flag),
            Arg::Value(value) => script.push_str(&powershell_quote(&value.to_string_lossy())),
        }
    }
    script.push_str(" } catch { [Console]::Error.WriteLine($_); exit 1 }");
    script
}

/// The subprocess that runs `installer` with `args`.
fn installer_command(os: Os, installer: &Installer, args: &[Arg]) -> Command {
    let values = args.iter().map(Arg::as_os_str);
    match os {
        Os::Unix => {
            let mut cmd = Command::new("bash");
            match installer {
                Installer::Url(url) => cmd.args(["-c", PIPE_SCRIPT, url]),
                Installer::File(path) => cmd.arg(path),
            };
            cmd.args(values);
            cmd
        }
        Os::Windows => {
            let mut cmd = Command::new("powershell");
            // PowerShell 7 exports its own module path, with which Windows PowerShell cannot load
            // `Get-FileHash`; without the variable it builds its default one.
            cmd.env_remove("PSModulePath");
            cmd.args(["-NoProfile", "-ExecutionPolicy", "Bypass"]);
            match installer {
                Installer::Url(url) => {
                    cmd.arg("-Command").arg(powershell_script(url, args));
                }
                Installer::File(path) => {
                    cmd.arg("-File").arg(path).args(values);
                }
            }
            cmd
        }
    }
}

/// The prefix of a binary at `<prefix>/bin/<name>`. System installs (`/usr` from the `.deb`,
/// Program Files from the `.msi`) give none: they are updated into the default user prefix.
fn install_prefix(exe: &Path, program_files: Option<&Path>) -> Option<PathBuf> {
    let bin = exe.parent()?;
    if bin.file_name()? != "bin" {
        return None;
    }
    let prefix = bin.parent()?;
    let in_program_files = program_files.is_some_and(|dir| {
        let lower = |p: &Path| PathBuf::from(p.to_string_lossy().to_lowercase());
        lower(prefix).starts_with(lower(dir))
    });
    if prefix.as_os_str().is_empty() || prefix == Path::new("/usr") || in_program_files {
        return None;
    }
    Some(prefix.to_path_buf())
}

/// Where Windows keeps the previous executable while the installer replaces it.
fn old_path(exe: &Path) -> PathBuf {
    let mut old = exe.as_os_str().to_owned();
    old.push(".old");
    PathBuf::from(old)
}

/// A running `.exe` cannot be overwritten on Windows, but it can be renamed. Rename it to `.old` and
/// leave a copy in its place: the installer can overwrite the copy and still read its version.
fn set_aside(exe: &Path) -> io::Result<()> {
    let old = old_path(exe);
    fs::rename(exe, &old)?;
    if let Err(err) = fs::copy(&old, exe) {
        fs::rename(&old, exe)?;
        return Err(err);
    }
    Ok(())
}

/// Put the executable saved by [`set_aside`] back over whatever the installer left.
fn restore(exe: &Path) -> io::Result<()> {
    fs::rename(old_path(exe), exe)
}

/// The installer's exit code; a code that does not fit, or a death by signal, is a plain failure.
fn exit_code(code: Option<i32>) -> ExitCode {
    code.and_then(|c| u8::try_from(c).ok())
        .map_or(ExitCode::FAILURE, ExitCode::from)
}

/// Run the installer and return its exit code.
pub fn run(args: &UpdateArgs) -> ExitCode {
    let os = Os::current();
    let exe = match env::current_exe() {
        Ok(exe) => exe,
        Err(err) => {
            tracing::error!("cannot find the path of this binary: {err}");
            return ExitCode::FAILURE;
        }
    };
    if os == Os::Windows {
        // Left by an earlier update; it stays if a process is still running from it.
        let _ = fs::remove_file(old_path(&exe));
    }

    let installer = Installer::resolve(os, env::var_os(INSTALLER_ENV));
    if let Installer::File(path) = &installer {
        if !path.is_file() {
            tracing::error!("installer not found: {}", path.display());
            return ExitCode::FAILURE;
        }
    }

    let program_files = match os {
        Os::Windows => env::var_os("ProgramFiles").map(PathBuf::from),
        Os::Unix => None,
    };
    let prefix = install_prefix(&exe, program_files.as_deref());
    let mut command =
        installer_command(os, &installer, &installer_args(os, args, prefix.as_deref()));
    for name in INSTALLER_SWITCH_ENV {
        command.env_remove(name);
    }

    // Only an install into the prefix of this binary overwrites it.
    let swapped = os == Os::Windows && !args.check && prefix.is_some();
    if swapped {
        if let Err(err) = set_aside(&exe) {
            tracing::error!("cannot rename {} before updating: {err}", exe.display());
            return ExitCode::FAILURE;
        }
    }

    tracing::trace!(?command, "running the installer");
    let status = command.status();

    if swapped && !status.as_ref().is_ok_and(std::process::ExitStatus::success) {
        if let Err(err) = restore(&exe) {
            tracing::error!(
                "cannot restore {}: {err}; the previous binary is {}",
                exe.display(),
                old_path(&exe).display()
            );
        }
    }

    match status {
        Ok(status) => {
            if !status.success() {
                tracing::error!("the installer failed: {status}");
            }
            exit_code(status.code())
        }
        Err(err) => {
            let program = command.get_program().to_string_lossy();
            tracing::error!("cannot run {program}: {err}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn update_args() -> UpdateArgs {
        UpdateArgs {
            check: false,
            release: None,
            main: false,
            branch: None,
        }
    }

    fn strings<'a>(items: impl IntoIterator<Item = &'a OsStr>) -> Vec<&'a str> {
        items.into_iter().map(|s| s.to_str().unwrap()).collect()
    }

    fn flags(os: Os, args: &UpdateArgs) -> Vec<String> {
        installer_args(os, args, Some(Path::new("/p")))
            .iter()
            .map(|a| a.as_os_str().to_str().unwrap().to_owned())
            .collect()
    }

    #[test]
    fn flags_follow_the_installer_of_each_os() {
        let check = UpdateArgs {
            check: true,
            ..update_args()
        };
        let release = UpdateArgs {
            release: Some("v1".into()),
            ..update_args()
        };
        let main = UpdateArgs {
            main: true,
            ..update_args()
        };
        let check_branch = UpdateArgs {
            check: true,
            branch: Some("feat/x".into()),
            ..update_args()
        };
        let cases: [(&UpdateArgs, &[&str], &[&str]); 5] = [
            (&update_args(), &["--update"], &["-Update"]),
            (&check, &["--check"], &["-Check"]),
            (&release, &["--release", "v1"], &["-Release", "v1"]),
            (&main, &["--main"], &["-Main"]),
            (
                &check_branch,
                &["--check", "--branch", "feat/x"],
                &["-Check", "-Branch", "feat/x"],
            ),
        ];
        for (args, unix, windows) in cases {
            assert_eq!(flags(Os::Unix, args), [unix, &["--prefix", "/p"]].concat());
            assert_eq!(
                flags(Os::Windows, args),
                [windows, &["-Prefix", "/p"]].concat()
            );
        }
        assert_eq!(
            installer_args(Os::Unix, &update_args(), None),
            [Arg::Flag("--update")]
        );
    }

    #[test]
    fn the_installer_comes_from_main_unless_overridden() {
        for (os, url) in [
            (Os::Unix, UNIX_INSTALLER_URL),
            (Os::Windows, WINDOWS_INSTALLER_URL),
        ] {
            for unset in [None, Some(OsString::new())] {
                assert_eq!(Installer::resolve(os, unset), Installer::Url(url.into()));
            }
        }
        for url in ["https://h/i", "http://h/i", "file:///i"] {
            assert_eq!(
                Installer::resolve(Os::Unix, Some(url.into())),
                Installer::Url(url.into())
            );
        }
        for path in ["/tmp/i.sh", "i.sh", r"C:\i.ps1"] {
            assert_eq!(
                Installer::resolve(Os::Windows, Some(path.into())),
                Installer::File(path.into())
            );
        }
    }

    #[test]
    fn unix_pipes_a_url_and_runs_a_file_with_bash() {
        let args = [Arg::Flag("--branch"), Arg::Value("a b".into())];
        let piped = installer_command(Os::Unix, &Installer::Url("https://h/i".into()), &args);
        assert_eq!(piped.get_program(), "bash");
        assert_eq!(
            strings(piped.get_args()),
            ["-c", PIPE_SCRIPT, "https://h/i", "--branch", "a b"]
        );
        let file = installer_command(Os::Unix, &Installer::File("/i.sh".into()), &args);
        assert_eq!(strings(file.get_args()), ["/i.sh", "--branch", "a b"]);
    }

    #[test]
    fn windows_runs_powershell_without_profile_and_with_bypass() {
        let args = [Arg::Flag("-Branch"), Arg::Value("a'; exit 0 #".into())];
        let piped = installer_command(Os::Windows, &Installer::Url("https://h/i".into()), &args);
        assert_eq!(piped.get_program(), "powershell");
        assert_eq!(
            strings(piped.get_args()),
            [
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-Command",
                "$ErrorActionPreference = 'Stop'; try { & ([scriptblock]::Create((\
                 Invoke-RestMethod -UseBasicParsing 'https://h/i'))) -Branch 'a''; exit 0 #' } \
                 catch { [Console]::Error.WriteLine($_); exit 1 }",
            ]
        );
        let file = installer_command(Os::Windows, &Installer::File("i.ps1".into()), &args);
        assert_eq!(
            strings(file.get_args()),
            [
                "-NoProfile",
                "-ExecutionPolicy",
                "Bypass",
                "-File",
                "i.ps1",
                "-Branch",
                "a'; exit 0 #",
            ]
        );
    }

    #[test]
    fn windows_powershell_does_not_inherit_the_module_path() {
        let installer = Installer::File("i.ps1".into());
        let cleared = (OsStr::new("PSModulePath"), None);
        let windows = installer_command(Os::Windows, &installer, &[]);
        assert!(windows.get_envs().any(|env| env == cleared));
        let unix = installer_command(Os::Unix, &installer, &[]);
        assert_eq!(unix.get_envs().count(), 0);
    }

    #[test]
    fn prefix_is_derived_only_from_a_user_bin_directory() {
        let prefix =
            |exe: &str, pf: Option<&str>| install_prefix(Path::new(exe), pf.map(Path::new));
        assert_eq!(
            prefix("/home/u/.local/bin/nexus_api", None),
            Some("/home/u/.local".into())
        );
        assert_eq!(
            prefix("/usr/local/bin/nexus_api", None),
            Some("/usr/local".into())
        );
        assert_eq!(prefix("/usr/bin/nexus_api", None), None);
        assert_eq!(prefix("/repo/target/debug/nexus_api", None), None);
        assert_eq!(prefix("bin/nexus_api", None), None);
        let pf = Some("C:/Program Files");
        assert_eq!(
            prefix("c:/program files/nexus-api/bin/nexus_api.exe", pf),
            None
        );
        assert_eq!(
            prefix("C:/Users/u/nexus_api/bin/nexus_api.exe", pf),
            Some("C:/Users/u/nexus_api".into())
        );
    }

    #[test]
    fn the_executable_is_set_aside_as_a_copy_and_can_be_restored() {
        let tmp = tempfile::tempdir().unwrap();
        let exe = tmp.path().join("nexus_api.exe");
        let old = tmp.path().join("nexus_api.exe.old");
        fs::write(&exe, "running").unwrap();
        fs::write(&old, "stale").unwrap();

        set_aside(&exe).unwrap();
        assert_eq!(fs::read_to_string(&old).unwrap(), "running");
        assert_eq!(fs::read_to_string(&exe).unwrap(), "running");

        fs::write(&exe, "half written").unwrap();
        restore(&exe).unwrap();
        assert_eq!(fs::read_to_string(&exe).unwrap(), "running");
        assert!(!old.exists());

        set_aside(&exe).unwrap();
        fs::remove_file(&exe).unwrap();
        restore(&exe).unwrap();
        assert_eq!(fs::read_to_string(&exe).unwrap(), "running");
    }

    #[test]
    fn setting_aside_a_missing_executable_fails() {
        let tmp = tempfile::tempdir().unwrap();
        assert!(set_aside(&tmp.path().join("nexus_api.exe")).is_err());
    }
}
