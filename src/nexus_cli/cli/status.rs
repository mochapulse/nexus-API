//! The `version` command: status of this binary. Works offline and creates nothing.

use std::{
    env,
    ffi::OsString,
    fmt,
    io::{self, Write},
    path::{Path, PathBuf},
    process::ExitCode,
};

use common::paths;

use crate::VERSION;

/// How the running binary was installed, judged by the directory that holds it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum InstallKind {
    /// The default prefix of the installers: `~/.local` or `%LOCALAPPDATA%\nexus_cli`.
    UserPrefix,
    /// The `.deb` (`/usr/bin`) or the `.msi` (`%ProgramFiles%\nexus-cli\bin`).
    SystemPackage,
    /// `cargo install`.
    Cargo,
    Unknown,
}

impl fmt::Display for InstallKind {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(match self {
            Self::UserPrefix => "user prefix",
            Self::SystemPackage => "system package",
            Self::Cargo => "cargo",
            Self::Unknown => "unknown",
        })
    }
}

/// Binary directories of each install kind on one system.
#[derive(Debug, Default)]
struct InstallDirs {
    user: Option<PathBuf>,
    system: Option<PathBuf>,
    cargo: Vec<PathBuf>,
    /// Windows file names do not distinguish case.
    ignore_case: bool,
}

fn install_dirs(windows: bool, var: impl Fn(&str) -> Option<OsString>) -> InstallDirs {
    let dir = |name: &str| var(name).filter(|v| !v.is_empty()).map(PathBuf::from);
    let user_home = dir(if windows { "USERPROFILE" } else { "HOME" });
    let (user, system) = if windows {
        (
            dir("LOCALAPPDATA").map(|d| d.join("nexus_cli").join("bin")),
            dir("ProgramFiles").map(|d| d.join("nexus-cli").join("bin")),
        )
    } else {
        (
            user_home.as_ref().map(|d| d.join(".local").join("bin")),
            Some(PathBuf::from("/usr/bin")),
        )
    };
    let cargo = [dir("CARGO_HOME"), user_home.map(|d| d.join(".cargo"))]
        .into_iter()
        .flatten()
        .map(|d| d.join("bin"))
        .collect();
    InstallDirs {
        user,
        system,
        cargo,
        ignore_case: windows,
    }
}

fn install_kind(exe: &Path, dirs: &InstallDirs) -> InstallKind {
    let Some(parent) = exe.parent() else {
        return InstallKind::Unknown;
    };
    // Both sides are resolved, so a directory reached through a symlink still matches. Resolving both
    // also keeps them comparable on Windows, where `canonicalize` returns `\\?\` paths.
    let comparable = |p: &Path| {
        let p = p.canonicalize().unwrap_or_else(|_| p.to_path_buf());
        if dirs.ignore_case {
            PathBuf::from(p.to_string_lossy().to_lowercase())
        } else {
            p
        }
    };
    let parent = comparable(parent);
    let holds = |dir: &PathBuf| comparable(dir) == parent;

    if dirs.cargo.iter().any(holds) {
        InstallKind::Cargo
    } else if dirs.user.as_ref().is_some_and(holds) {
        InstallKind::UserPrefix
    } else if dirs.system.as_ref().is_some_and(holds) {
        InstallKind::SystemPackage
    } else {
        InstallKind::Unknown
    }
}

/// Target triple from the parts known at build time (`std::env::consts` and `target_env`).
fn target_triple(arch: &str, os: &str, abi: &str) -> String {
    let platform = match os {
        "macos" => "apple-darwin".to_owned(),
        "windows" => format!("pc-windows-{abi}"),
        _ if abi.is_empty() => format!("unknown-{os}"),
        _ => format!("unknown-{os}-{abi}"),
    };
    format!("{arch}-{platform}")
}

fn current_target() -> String {
    let abi = if cfg!(target_env = "gnu") {
        "gnu"
    } else if cfg!(target_env = "musl") {
        "musl"
    } else if cfg!(target_env = "msvc") {
        "msvc"
    } else {
        ""
    };
    target_triple(env::consts::ARCH, env::consts::OS, abi)
}

/// The value of `name`; an unset `HOME` is the home of the account, as for the data home.
fn install_var(
    name: &str,
    var: impl Fn(&str) -> Option<OsString>,
    account_home: impl Fn() -> Option<PathBuf>,
) -> Option<OsString> {
    var(name).or_else(|| {
        (name == "HOME")
            .then(account_home)
            .flatten()
            .map(PathBuf::into_os_string)
    })
}

fn report() -> String {
    let exe = env::current_exe();
    let kind = exe.as_ref().map_or(InstallKind::Unknown, |exe| {
        let var = |name: &str| install_var(name, |n| env::var_os(n), env::home_dir);
        install_kind(exe, &install_dirs(cfg!(windows), var))
    });
    let exe = exe.map_or_else(|_| "unknown".to_owned(), |p| p.display().to_string());
    format!(
        "{name} {VERSION}\n\
         executable: {exe}\n\
         installed: {kind}\n\
         target: {target}\n\
         data home: {home}\n",
        name = env!("CARGO_PKG_NAME"),
        target = current_target(),
        home = paths::home().display(),
    )
}

/// Print the status of this binary on stdout.
pub fn run() -> ExitCode {
    match io::stdout().lock().write_all(report().as_bytes()) {
        Ok(()) => ExitCode::SUCCESS,
        Err(error) => {
            tracing::error!("cannot write the status: {error}");
            ExitCode::FAILURE
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn path(parts: &[&str]) -> PathBuf {
        parts.iter().collect()
    }

    fn exe_in(parts: &[&str]) -> PathBuf {
        path(parts).join("nexus_cli")
    }

    fn dirs(windows: bool, vars: &[(&str, PathBuf)]) -> InstallDirs {
        install_dirs(windows, |name| {
            vars.iter()
                .find(|(key, _)| *key == name)
                .map(|(_, value)| value.clone().into_os_string())
        })
    }

    #[test]
    fn unix_install_kind_follows_the_directory_of_the_executable() {
        let dirs = dirs(
            false,
            &[
                ("HOME", path(&["/", "u"])),
                ("CARGO_HOME", path(&["/", "c"])),
            ],
        );
        for (parent, kind) in [
            (&["/", "u", ".local", "bin"][..], InstallKind::UserPrefix),
            (&["/", "usr", "bin"], InstallKind::SystemPackage),
            (&["/", "u", ".cargo", "bin"], InstallKind::Cargo),
            (&["/", "c", "bin"], InstallKind::Cargo),
            (&["/", "usr", "local", "bin"], InstallKind::Unknown),
            (&["/", "u", ".local", "bin", "sub"], InstallKind::Unknown),
            (&["/", "U", ".local", "bin"], InstallKind::Unknown),
        ] {
            assert_eq!(install_kind(&exe_in(parent), &dirs), kind, "{parent:?}");
        }
    }

    #[test]
    fn windows_install_kind_uses_its_directories_and_ignores_case() {
        let dirs = dirs(
            true,
            &[
                ("USERPROFILE", path(&["Users", "u"])),
                ("LOCALAPPDATA", path(&["Users", "u", "AppData", "Local"])),
                ("ProgramFiles", path(&["Program Files"])),
            ],
        );
        for (parent, kind) in [
            (
                &["users", "U", "appdata", "local", "nexus_cli", "bin"][..],
                InstallKind::UserPrefix,
            ),
            (
                &["Program Files", "nexus-cli", "bin"],
                InstallKind::SystemPackage,
            ),
            (&["Users", "u", ".cargo", "bin"], InstallKind::Cargo),
            (&["usr", "bin"], InstallKind::Unknown),
        ] {
            assert_eq!(install_kind(&exe_in(parent), &dirs), kind, "{parent:?}");
        }
    }

    #[test]
    fn missing_variables_and_a_bare_path_are_unknown() {
        let dirs = dirs(false, &[("HOME", PathBuf::new())]);
        assert_eq!(dirs.user, None);
        assert_eq!(dirs.cargo, Vec::<PathBuf>::new());
        for exe in [exe_in(&[".local", "bin"]), PathBuf::from("/")] {
            assert_eq!(install_kind(&exe, &dirs), InstallKind::Unknown, "{exe:?}");
        }
    }

    #[test]
    fn an_unset_home_is_the_home_of_the_account() {
        let account = || Some(path(&["/", "u"]));
        let unset = |name: &str| install_var(name, |_| None, account);
        let dirs = install_dirs(false, unset);
        let kind = |parent: &[&str]| install_kind(&exe_in(parent), &dirs);
        assert_eq!(kind(&["/", "u", ".local", "bin"]), InstallKind::UserPrefix);
        assert_eq!(kind(&["/", "u", ".cargo", "bin"]), InstallKind::Cargo);
        // Only `HOME` falls back, and only when it is unset.
        assert_eq!(unset("CARGO_HOME"), None);
        assert_eq!(
            install_var("HOME", |_| Some("/h".into()), account),
            Some("/h".into())
        );
    }

    #[test]
    fn install_kinds_have_the_documented_names() {
        let names = [
            InstallKind::UserPrefix,
            InstallKind::SystemPackage,
            InstallKind::Cargo,
            InstallKind::Unknown,
        ]
        .map(|kind| kind.to_string());
        assert_eq!(names, ["user prefix", "system package", "cargo", "unknown"]);
    }

    #[test]
    fn target_triples_match_the_rust_names() {
        for (arch, os, abi, triple) in [
            ("x86_64", "linux", "gnu", "x86_64-unknown-linux-gnu"),
            ("aarch64", "linux", "musl", "aarch64-unknown-linux-musl"),
            ("x86_64", "windows", "msvc", "x86_64-pc-windows-msvc"),
            ("x86_64", "windows", "gnu", "x86_64-pc-windows-gnu"),
            ("aarch64", "macos", "", "aarch64-apple-darwin"),
            ("x86_64", "freebsd", "", "x86_64-unknown-freebsd"),
        ] {
            assert_eq!(target_triple(arch, os, abi), triple);
        }
    }
}
