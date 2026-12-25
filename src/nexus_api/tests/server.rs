//! Integration tests that run the real server.

use std::{
    io::{BufRead, BufReader, Read, Write},
    net::{TcpListener, TcpStream},
    process::{Child, Command, Stdio},
};
#[cfg(unix)]
use std::{
    thread,
    time::{Duration, Instant},
};

fn nexus_api() -> Command {
    let mut cmd = Command::new(env!("CARGO_BIN_EXE_nexus_api"));
    cmd.env_remove("NEXUS_API_BIND")
        .env_remove("FORCE_COLOR")
        .env("NO_COLOR", "1");
    cmd
}

fn version_file() -> String {
    std::fs::read_to_string(concat!(env!("CARGO_MANIFEST_DIR"), "/../../VERSION"))
        .unwrap()
        .trim()
        .to_owned()
}

/// A running server on a port chosen by the system; killed when dropped.
struct Server {
    child: Child,
    address: String,
}

impl Server {
    fn start(mut command: Command) -> Self {
        let mut child = command.stderr(Stdio::piped()).spawn().unwrap();
        let mut line = String::new();
        BufReader::new(child.stderr.as_mut().unwrap())
            .read_line(&mut line)
            .unwrap();
        let address = line
            .trim_end()
            .split_once("listening on http://")
            .unwrap_or_else(|| panic!("unexpected first line: {line}"))
            .1
            .to_owned();
        Self { child, address }
    }

    /// The whole response to `GET path`.
    fn get(&self, path: &str) -> String {
        let mut stream = TcpStream::connect(&self.address).unwrap();
        write!(
            stream,
            "GET {path} HTTP/1.1\r\nHost: test\r\nConnection: close\r\n\r\n"
        )
        .unwrap();
        let mut response = String::new();
        stream.read_to_string(&mut response).unwrap();
        response
    }
}

impl Drop for Server {
    fn drop(&mut self) {
        let _ = self.child.kill();
        let _ = self.child.wait();
    }
}

fn local() -> Command {
    let mut cmd = nexus_api();
    cmd.args(["-b", "127.0.0.1:0"]);
    cmd
}

#[test]
fn health_answers_ok_with_the_version_and_is_not_cached() {
    let server = Server::start(local());
    let response = server.get("/api/v1/health");
    let (head, body) = response.split_once("\r\n\r\n").unwrap();
    assert!(head.starts_with("HTTP/1.1 200"), "{head}");
    assert!(
        head.to_lowercase().contains("cache-control: no-store"),
        "{head}"
    );
    let body: serde_json::Value = serde_json::from_str(body).unwrap();
    assert_eq!(body["status"], "ok");
    assert_eq!(body["version"], version_file().as_str());
    assert!(body["uptime_seconds"].is_u64(), "{body}");
    assert_eq!(body.as_object().unwrap().len(), 3, "{body}");
}

#[test]
fn any_other_path_is_not_found() {
    let server = Server::start(local());
    for path in ["/", "/health", "/api/v1", "/api/v1/poweroff"] {
        let response = server.get(path);
        assert!(response.starts_with("HTTP/1.1 404"), "{path}: {response}");
    }
}

#[test]
fn the_address_comes_from_the_variable_too() {
    let mut cmd = nexus_api();
    cmd.env("NEXUS_API_BIND", "127.0.0.1:0");
    let server = Server::start(cmd);
    assert!(
        server.address.starts_with("127.0.0.1:"),
        "{}",
        server.address
    );
    assert!(server.get("/api/v1/health").starts_with("HTTP/1.1 200"));
}

#[test]
fn a_busy_port_is_an_error() {
    let taken = TcpListener::bind("127.0.0.1:0").unwrap();
    let address = taken.local_addr().unwrap().to_string();
    let out = nexus_api().args(["--bind", &address]).output().unwrap();
    assert_eq!(out.status.code(), Some(1));
    let stderr = String::from_utf8(out.stderr).unwrap();
    assert!(
        stderr.contains(&format!("cannot serve on {address}")),
        "{stderr}"
    );
}

#[test]
fn every_version_flag_prints_one_line() {
    for flag in ["-v", "-V", "--version"] {
        let out = nexus_api().arg(flag).output().unwrap();
        assert_eq!(out.status.code(), Some(0), "{flag}");
        assert_eq!(
            String::from_utf8(out.stdout).unwrap(),
            format!("nexus-api {}\n", version_file())
        );
        assert_eq!(out.stderr, Vec::<u8>::new(), "{flag}");
    }
}

#[test]
fn help_lists_the_short_forms_first_and_the_default_address() {
    let out = nexus_api().arg("-h").output().unwrap();
    assert_eq!(out.status.code(), Some(0));
    let help = String::from_utf8(out.stdout).unwrap();
    for text in [
        "-b, --bind <IP:PORT>",
        "0.0.0.0:47103",
        "-v, --version",
        "-h, --help",
    ] {
        assert!(help.contains(text), "{text}: {help}");
    }
}

/// Sends `signal` to the server, as `kill` spells it.
#[cfg(unix)]
fn send(server: &Server, signal: &str) {
    let sent = Command::new("kill")
        .args([signal, &server.child.id().to_string()])
        .status()
        .unwrap();
    assert!(sent.success());
}

/// The exit code of the server, which must end before `limit`.
#[cfg(unix)]
fn exit_code_within(server: &mut Server, limit: Duration) -> Option<i32> {
    let start = Instant::now();
    loop {
        if let Some(status) = server.child.try_wait().unwrap() {
            return status.code();
        }
        assert!(start.elapsed() < limit, "still running after {limit:?}");
        thread::sleep(Duration::from_millis(20));
    }
}

/// A connection that has sent only the start of a request, already accepted by the server.
#[cfg(unix)]
fn unfinished_request(server: &Server) -> TcpStream {
    let mut stream = TcpStream::connect(&server.address).unwrap();
    write!(stream, "GET /api/v1/health HTTP/1.1\r\nHost: test\r\n").unwrap();
    // Connections are accepted in order: answering a later one proves this one was.
    server.get("/api/v1/health");
    stream
}

#[cfg(unix)]
#[test]
fn a_stop_signal_ends_it_with_success() {
    for signal in ["-TERM", "-INT"] {
        let mut server = Server::start(local());
        // Answering proves that the signal handlers are installed.
        server.get("/api/v1/health");
        send(&server, signal);
        // At once: well before the time given to unfinished requests.
        let code = exit_code_within(&mut server, Duration::from_secs(3));
        assert_eq!(code, Some(0), "{signal}");
    }
}

#[cfg(unix)]
#[test]
fn an_unfinished_request_does_not_keep_it_running() {
    for signal in ["-TERM", "-INT"] {
        let mut server = Server::start(local());
        let _client = unfinished_request(&server);
        send(&server, signal);
        let code = exit_code_within(&mut server, Duration::from_secs(6));
        assert_eq!(code, Some(0), "{signal}");
    }
}

#[cfg(unix)]
#[test]
fn a_request_finished_after_the_stop_signal_is_answered() {
    let mut server = Server::start(local());
    let mut client = unfinished_request(&server);
    send(&server, "-TERM");
    // New connections are refused once the server has started to stop.
    let sent = Instant::now();
    while TcpStream::connect(&server.address).is_ok() {
        assert!(sent.elapsed() < Duration::from_secs(3), "still accepting");
        thread::sleep(Duration::from_millis(20));
    }
    write!(client, "Connection: close\r\n\r\n").unwrap();
    let mut response = String::new();
    client.read_to_string(&mut response).unwrap();
    assert!(response.starts_with("HTTP/1.1 200"), "{response}");
    let code = exit_code_within(&mut server, Duration::from_secs(3));
    assert_eq!(code, Some(0));
}
