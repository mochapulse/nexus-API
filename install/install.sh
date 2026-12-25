#!/usr/bin/env bash
# nexus_cli installer for Linux (and macOS source builds). Nothing is cloned.
#
#   curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash
#   curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- -m
#   curl -fsSL https://raw.githubusercontent.com/mochapulse/nexus-API/main/install/install.sh | bash -s -- --feat/mybranch
#
# Run it with --help for every option.

# Parsed by any POSIX shell, so a wrong interpreter gets a clear message instead of a syntax error.
[ -n "${BASH_VERSION:-}" ] || { echo "nexus_cli install: run this script with bash" >&2; exit 1; }

set -euo pipefail

REPO_SLUG="${NEXUS_API_REPO:-mochapulse/nexus-API}"
PROGRAM="nexus_cli"
BIN_NAME="nexus-cli"   # what --version prints and the .deb package name
LOG_NAME="nexus_cli.install"
MIN_RUST="1.87"
SENTINEL_BEGIN="# >>> nexus_cli >>>"
SENTINEL_END="# <<< nexus_cli <<<"

# ── Logger (drbe-stack format) ─────────────────────────────────────────
# [YYYY-MM-DD HH:MM:SS.mmm] LEVEL name.func message   on stderr.
# Timezone America/Bogota (UTC when the zone is unknown). NO_COLOR turns colors off,
# FORCE_COLOR turns them on, otherwise they show only on a terminal.
VERBOSE=0

if [ -n "${NO_COLOR:-}" ]; then
    USE_COLOR=0
elif [ -n "${FORCE_COLOR:-}" ] || [ -t 2 ]; then
    USE_COLOR=1
else
    USE_COLOR=0
fi

_stamp() {
    local out
    out="$(TZ=America/Bogota date '+%Y-%m-%d %H:%M:%S.%N' 2>/dev/null || true)"
    case "$out" in
        *.[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]) printf '%s' "${out%??????}" ;;
        *) printf '%s.000' "$(TZ=America/Bogota date '+%Y-%m-%d %H:%M:%S')" ;;
    esac
}

_log() {
    local level="$1" color="$2" func="${FUNCNAME[2]:-main}"
    shift 2
    if [ "$USE_COLOR" -eq 1 ]; then
        printf '[%s] \033[%sm%s\033[0m \033[2m%s.%s\033[0m %s\n' \
            "$(_stamp)" "$color" "$level" "$LOG_NAME" "$func" "$*" >&2
    else
        printf '[%s] %s %s.%s %s\n' "$(_stamp)" "$level" "$LOG_NAME" "$func" "$*" >&2
    fi
}

log_debug() { if [ "$VERBOSE" -eq 1 ]; then _log DEBUG 90 "$@"; fi; }
log_info()  { _log INFO 35 "$@"; }
log_warn()  { _log WARNING 33 "$@"; }
log_error() { _log ERROR 31 "$@"; }
die()       { log_error "$@"; exit 1; }

# ── Options ────────────────────────────────────────────────────────────
MODE="release"      # release | branch
REF=""              # release tag (empty = latest) or branch name
PREFIX="${HOME}/.local"
ACTION="install"
CHECK=0

usage() {
    cat <<EOF
Usage: install.sh [option]

Source (default: the latest GitHub Release):
  -r, --release <tag>  install that release, for example v0.0.5
  -m, --main           build the latest commit of main (no release needed)
  --<type>/<name>      build the latest commit of that branch, for example --feat/mybranch
  -b, --branch <name>  same, for any branch name

Other options:
  -p, --prefix <dir>   install under <dir>/bin (default: ~/.local)
  -u, --update         install the latest release only when it is newer than what is installed
  -c, --check          show the installed and latest versions and change nothing; combines with
                       --prefix and a source option (cannot be combined with --uninstall); fails
                       when the --release tag does not exist
  -x, --uninstall      remove every install found and the PATH entry (data in ~/.nexus_api is kept)
  -v, --verbose        show debug messages
  -h, --help           show this help

Earlier installs (this prefix, /usr/local, the .deb, ~/.cargo, anything on PATH) are found and removed
right before the new binary is placed.

Piped: curl -fsSL <raw install.sh url> | bash -s -- -m
Environment: NEXUS_API_REPO=owner/name (default mochapulse/nexus-API), GITHUB_TOKEN (API limits)
EOF
}

parse_args() {
    while [ $# -gt 0 ]; do
        case "$1" in
            -m|--main) MODE="branch"; REF="main" ;;
            -b|--branch)
                [ $# -ge 2 ] || die "--branch needs a branch name"
                MODE="branch"; REF="$2"; shift ;;
            --branch=*) MODE="branch"; REF="${1#--branch=}" ;;
            -r|--release)
                [ $# -ge 2 ] || die "--release needs a tag, for example v0.0.5"
                MODE="release"; REF="$2"; shift ;;
            --release=*) MODE="release"; REF="${1#--release=}" ;;
            -p|--prefix)
                [ $# -ge 2 ] || die "--prefix needs a directory"
                PREFIX="$2"; shift ;;
            --prefix=*) PREFIX="${1#--prefix=}" ;;
            -u|--update) ACTION="update" ;;
            -c|--check) CHECK=1 ;;
            -x|--uninstall) ACTION="uninstall" ;;
            --verbose|-v) VERBOSE=1 ;;
            -h|--help) usage; exit 0 ;;
            --*/*) MODE="branch"; REF="${1#--}" ;;
            *) usage >&2; die "unknown option: $1 (for a branch use --branch <name>)" ;;
        esac
        shift
    done
    [ -n "$PREFIX" ] || die "--prefix must not be empty"
    if [ "$MODE" = "branch" ] && [ -z "$REF" ]; then die "empty branch name"; fi
    # --check wins over --update, and never runs an uninstall.
    if [ "$CHECK" -eq 1 ]; then
        [ "$ACTION" != "uninstall" ] || die "--check cannot be combined with --uninstall"
        ACTION="check"
    fi
    return 0
}

# ── Platform detection ─────────────────────────────────────────────────
OS="$(uname -s)"
ARCH="$(uname -m)"
PM=""           # apt | dnf | yum | zypper | pacman | apk | brew | none
DISTRO="unknown"
SUDO=""

detect_distro() {
    if [ "$OS" = "Darwin" ]; then
        DISTRO="macos"
        if command -v brew >/dev/null 2>&1; then PM="brew"; else PM="none"; fi
        return
    fi
    local id="" like=""
    if [ -r /etc/os-release ]; then
        # shellcheck disable=SC1091
        id="$(. /etc/os-release && printf '%s' "${ID:-}")"
        # shellcheck disable=SC1091
        like="$(. /etc/os-release && printf '%s' "${ID_LIKE:-}")"
    fi
    DISTRO="${id:-unknown}"
    case " $id $like " in
        *" debian "*|*" ubuntu "*) PM="apt" ;;
        *" fedora "*|*" rhel "*|*" centos "*)
            if command -v dnf >/dev/null 2>&1; then PM="dnf"; else PM="yum"; fi ;;
        *" suse "*|*" opensuse "*|*" sles "*) PM="zypper" ;;
        *" arch "*) PM="pacman" ;;
        *" alpine "*) PM="apk" ;;
    esac
    if [ -z "$PM" ]; then
        local candidate
        for candidate in apt-get dnf yum zypper pacman apk; do
            if command -v "$candidate" >/dev/null 2>&1; then
                PM="${candidate/apt-get/apt}"
                break
            fi
        done
    fi
    PM="${PM:-none}"
}

is_musl() {
    local info=""
    if command -v ldd >/dev/null 2>&1; then info="$(ldd --version 2>&1 || true)"; fi
    case "$info" in *[Mm][Uu][Ss][Ll]*) return 0 ;; esac
    ls /lib/ld-musl-* >/dev/null 2>&1
}

release_asset_supported() {
    [ "$OS" = "Linux" ] || return 1
    case "$ARCH" in x86_64|amd64) ;; *) return 1 ;; esac
    ! is_musl
}

# ── Packages ───────────────────────────────────────────────────────────
need_root() {
    if [ "$(id -u)" -eq 0 ]; then
        SUDO=""
    elif command -v sudo >/dev/null 2>&1; then
        SUDO="sudo"
    else
        die "need root to install: $*. Install it and run this script again."
    fi
}

# pkg_install <logical name>...   logical names: curl tar certs toolchain
pkg_install() {
    local logical="$1" pkgs=""
    case "$PM:$logical" in
        apt:curl) pkgs="curl" ;;           apt:tar) pkgs="tar" ;;
        apt:certs) pkgs="ca-certificates" ;; apt:toolchain) pkgs="build-essential" ;;
        dnf:curl|yum:curl) pkgs="curl" ;;  dnf:tar|yum:tar) pkgs="tar" ;;
        dnf:certs|yum:certs) pkgs="ca-certificates" ;; dnf:toolchain|yum:toolchain) pkgs="gcc" ;;
        zypper:curl) pkgs="curl" ;;        zypper:tar) pkgs="tar" ;;
        zypper:certs) pkgs="ca-certificates" ;; zypper:toolchain) pkgs="gcc" ;;
        pacman:curl) pkgs="curl" ;;        pacman:tar) pkgs="tar" ;;
        pacman:certs) pkgs="ca-certificates" ;; pacman:toolchain) pkgs="gcc" ;;
        apk:curl) pkgs="curl" ;;           apk:tar) pkgs="tar" ;;
        apk:certs) pkgs="ca-certificates" ;; apk:toolchain) pkgs="gcc musl-dev" ;;
        *) die "cannot install '$logical' automatically (distro ${DISTRO}, package manager ${PM}); install it manually and run again" ;;
    esac
    need_root "$pkgs"
    log_info "Installing ${pkgs} with ${PM}"
    # shellcheck disable=SC2086  # $pkgs is a deliberate word list
    case "$PM" in
        apt) $SUDO apt-get update -y </dev/null && $SUDO apt-get install -y --no-install-recommends $pkgs </dev/null ;;
        dnf) $SUDO dnf install -y $pkgs </dev/null ;;
        yum) $SUDO yum install -y $pkgs </dev/null ;;
        zypper) $SUDO zypper --non-interactive install $pkgs </dev/null ;;
        pacman) $SUDO pacman -Sy --noconfirm --needed $pkgs </dev/null ;;
        apk) $SUDO apk add --no-cache $pkgs </dev/null ;;
    esac
}

ensure_downloader() {
    if command -v curl >/dev/null 2>&1; then
        log_debug "curl found"
    elif command -v wget >/dev/null 2>&1; then
        log_debug "wget found"
    else
        log_warn "Neither curl nor wget found"
        pkg_install curl
    fi
}

ensure_base_tools() {
    ensure_downloader
    command -v tar >/dev/null 2>&1 || pkg_install tar
    # curl and wget both need the system CA bundle to reach GitHub over HTTPS.
    if [ ! -e /etc/ssl/certs/ca-certificates.crt ] && [ ! -e /etc/pki/tls/certs/ca-bundle.crt ] \
        && [ ! -e /etc/ssl/ca-bundle.pem ] && [ ! -d /etc/ssl/certs ] && [ "$OS" = "Linux" ]; then
        pkg_install certs
    fi
}

# fetch <url> <output file>   (stdout when the file is "-")
fetch() {
    local url="$1" out="$2" auth=()
    log_debug "GET ${url}"
    if command -v curl >/dev/null 2>&1; then
        [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
        curl -fsSL --retry 3 ${auth[@]+"${auth[@]}"} -o "$out" "$url"
    else
        [ -z "${GITHUB_TOKEN:-}" ] || auth=(--header="Authorization: Bearer ${GITHUB_TOKEN}")
        wget -q ${auth[@]+"${auth[@]}"} -O "$out" "$url"
    fi
}

# ── Rust toolchain (source builds only) ────────────────────────────────
rust_ok() {
    command -v cargo >/dev/null 2>&1 || return 1
    local ver major minor want_major want_minor
    ver="$(rustc --version 2>/dev/null | sed -E 's/^rustc ([0-9]+)\.([0-9]+).*/\1 \2/')"
    [ -n "$ver" ] || return 1
    major="${ver%% *}"; minor="${ver##* }"
    want_major="${MIN_RUST%%.*}"; want_minor="${MIN_RUST##*.}"
    [ "$major" -gt "$want_major" ] || { [ "$major" -eq "$want_major" ] && [ "$minor" -ge "$want_minor" ]; }
}

ensure_rust() {
    # A C compiler and linker first: rustc itself needs them (on Alpine it does not even start without).
    command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1 || pkg_install toolchain
    # shellcheck disable=SC1091
    [ ! -r "${HOME}/.cargo/env" ] || . "${HOME}/.cargo/env"
    if rust_ok; then
        log_info "Rust found: $(rustc --version)"
    elif command -v rustup >/dev/null 2>&1; then
        log_info "Updating Rust (need ${MIN_RUST} or newer)"
        rustup update stable </dev/null
    else
        log_info "Installing Rust with rustup (need ${MIN_RUST} or newer)"
        local script="${WORK}/rustup-init.sh"
        fetch "https://sh.rustup.rs" "$script"
        sh "$script" -y --profile minimal --no-modify-path </dev/null
        # shellcheck disable=SC1091
        . "${HOME}/.cargo/env"
    fi
    rust_ok || die "Rust ${MIN_RUST} or newer is required to build from source"
}

# ── Resolve and download ───────────────────────────────────────────────
# The /releases/latest redirect needs no API call, so it is not subject to the API rate limit.
# Releases older than this use the previous program names; there is no support for them.
MIN_RELEASE="0.0.5"

require_supported() {
    local version="${1#v}"
    [ "$(printf '%s\n%s\n' "$MIN_RELEASE" "$version" | sort -V | head -n 1)" = "$MIN_RELEASE" ] \
        || die "release ${1} is not supported: use v${MIN_RELEASE} or newer"
}

latest_release_tag() {
    local url="https://github.com/${REPO_SLUG}/releases/latest" final="" tag="" body=""
    if command -v curl >/dev/null 2>&1; then
        final="$(curl -fsSIL -o /dev/null -w '%{url_effective}' "$url" 2>/dev/null || true)"
    else
        final="$(wget -q -S --spider --max-redirect=0 "$url" 2>&1 | sed -n -E 's/^ *[Ll]ocation: *//Ip' | tr -d '\r' | head -n 1 || true)"
    fi
    case "$final" in */releases/tag/*) tag="${final##*/releases/tag/}" ;; esac
    if [ -z "$tag" ]; then
        log_debug "no redirect from ${url}; asking the API"
        body="$(fetch "https://api.github.com/repos/${REPO_SLUG}/releases/latest" -)" \
            || die "cannot read the latest release of ${REPO_SLUG} (is there a release? set GITHUB_TOKEN if rate limited)"
        tag="$(sed -n -E 's/.*"tag_name"[[:space:]]*:[[:space:]]*"([^"]+)".*/\1/p' <<<"$body" | head -n 1)"
    fi
    [ -n "$tag" ] || die "the latest release of ${REPO_SLUG} has no tag"
    printf '%s' "$tag"
}

# http_status <url> [curl or wget header option]...   status of a HEAD request after redirects; 000 or
# nothing when there is no answer. Writes no file.
http_status() {
    local url="$1"
    shift
    if command -v curl >/dev/null 2>&1; then
        curl -sIL -g -o /dev/null -w '%{http_code}' "$@" "$url" 2>/dev/null || true
    else
        # GNU wget would save ~/.wget-hsts; busybox wget has neither that file nor the option.
        if wget --no-hsts --version >/dev/null 2>&1; then set -- --no-hsts "$@"; fi
        wget -S --spider "$@" "$url" 2>&1 | sed -n -E 's/^ *HTTP\/[0-9.]+ ([0-9]{3}).*/\1/p' | tail -n 1 || true
    fi
}

# require_release <tag>   fail unless the release exists. Its SHA256SUMS answers without the API and its
# rate limit; the API is asked only when that fails.
require_release() {
    local tag="$1" path page api auth=()
    local missing="release ${1} does not exist in ${REPO_SLUG}"
    case "$tag" in *..*) die "$missing" ;; esac
    path="${tag//\%/%25}"; path="${path//\#/%23}"; path="${path//\?/%3F}"; path="${path// /%20}"
    page="$(http_status "https://github.com/${REPO_SLUG}/releases/download/${path}/SHA256SUMS")"
    [ "$page" != "200" ] || return 0
    if [ -n "${GITHUB_TOKEN:-}" ]; then
        if command -v curl >/dev/null 2>&1; then auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
        else auth=(--header="Authorization: Bearer ${GITHUB_TOKEN}")
        fi
    fi
    api="$(http_status "https://api.github.com/repos/${REPO_SLUG}/releases/tags/${path}" ${auth[@]+"${auth[@]}"})"
    [ "$api" != "200" ] || return 0
    if [ "$page" = "404" ] || [ "$api" = "404" ]; then die "$missing"; fi
    die "cannot check that release ${tag} exists in ${REPO_SLUG} (HTTP ${page:-000}); check the network"
}

sha256_of() {
    if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
    else shasum -a 256 "$1" | cut -d' ' -f1
    fi
}

# ── Earlier installs ───────────────────────────────────────────────────
# run_root <cmd>...   run as root: directly, through sudo, or fail
run_root() {
    if [ "$(id -u)" -eq 0 ]; then "$@"
    elif command -v sudo >/dev/null 2>&1; then sudo "$@"
    else return 1
    fi
}

resolve_path() { readlink -f "$1" 2>/dev/null || printf '%s' "$1"; }

# find_installs   prints "<kind>|<real path>|<version>" for every distinct nexus-cli binary found.
# kind: deb (owned by the nexus-cli package), cargo (~/.cargo/bin) or file. The target comes first.
find_installs() {
    local cands=() p real kind ver seen=$'\n' out owner
    cands+=("${PREFIX}/bin/${PROGRAM}" "${HOME}/.local/bin/${PROGRAM}" "/usr/local/bin/${PROGRAM}"
            "/usr/bin/${PROGRAM}" "${HOME}/.cargo/bin/${PROGRAM}")
    while IFS= read -r p; do [ -z "$p" ] || cands+=("$p"); done < <(type -ap "$PROGRAM" 2>/dev/null || true)
    for p in "${cands[@]}"; do
        [ -f "$p" ] || continue
        real="$(resolve_path "$p")"
        case "$seen" in *$'\n'"${real}"$'\n'*) continue ;; esac
        seen="${seen}${real}"$'\n'
        out="$("$real" --version 2>/dev/null </dev/null | head -n 1 || true)"
        if [ "${out%% *}" != "$BIN_NAME" ]; then
            log_debug "ignoring ${real}: not a ${BIN_NAME} binary"
            continue
        fi
        ver="${out##* }"
        kind="file"
        case "$real" in "${HOME}/.cargo/bin/"*) kind="cargo" ;; esac
        if command -v dpkg >/dev/null 2>&1; then
            owner="$(dpkg -S "$real" 2>/dev/null || true)"
            case "$owner" in "${BIN_NAME}:"*) kind="deb" ;; esac
        fi
        printf '%s|%s|%s\n' "$kind" "$real" "$ver"
    done
}

# remove_previous [replace|keep-first]   remove every earlier install except the file at the target, which
# is overwritten. keep-first also keeps the first one found, the copy installed_version reports: use it
# when nothing is going to be installed.
remove_previous() {
    local kind path ver target index=0
    target="$(resolve_path "${PREFIX}/bin/${PROGRAM}")"
    while IFS='|' read -r -u 3 kind path ver; do
        [ -n "$kind" ] || continue
        index=$((index + 1))
        if [ "${1:-}" = "keep-first" ] && [ "$index" -eq 1 ]; then continue; fi
        if [ "$kind" = "file" ] && [ "$path" = "$target" ]; then
            if [ "${1:-}" = "replace" ]; then log_info "Replacing ${BIN_NAME} ${ver} at ${path}"; fi
            continue
        fi
        log_info "Removing earlier ${BIN_NAME} ${ver} (${kind}) at ${path}"
        case "$kind" in
            deb) run_root dpkg -r "$BIN_NAME" >/dev/null 2>&1 </dev/null || log_warn "could not remove the ${BIN_NAME} package; run: sudo dpkg -r ${BIN_NAME}" ;;
            cargo) { command -v cargo >/dev/null 2>&1 && cargo uninstall "$BIN_NAME" >/dev/null 2>&1; } || rm -f "$path" || true ;;
            *) rm -f "$path" 2>/dev/null || run_root rm -f "$path" 2>/dev/null </dev/null || true ;;
        esac
        if [ -e "$path" ]; then log_warn "${path} is still there; remove it by hand, it may shadow the new binary"; fi
    done 3< <(find_installs)
    hash -r 2>/dev/null || true
}

# installed_version   version of the first install found (the target's, when it exists), or nothing
installed_version() {
    local all first kind path ver
    all="$(find_installs)"
    first="${all%%$'\n'*}"
    IFS='|' read -r kind path ver <<<"$first"
    printf '%s' "$ver"
}

install_binary() {
    local bin="$1" dest="${PREFIX}/bin"
    remove_previous replace
    mkdir -p "$dest"
    install -m 0755 "$bin" "${dest}/${PROGRAM}"
    log_info "Installed ${dest}/${PROGRAM}"
}

install_release_asset() {
    local tag="$1" version="${1#v}" name base sums asset want got
    name="${PROGRAM}-${version}-x86_64-unknown-linux-gnu"
    base="https://github.com/${REPO_SLUG}/releases/download/${tag}"
    asset="${WORK}/${name}.tar.gz"
    sums="${WORK}/SHA256SUMS"
    log_info "Downloading ${name}.tar.gz"
    fetch "${base}/${name}.tar.gz" "$asset" || die "release ${tag} has no asset ${name}.tar.gz"
    if fetch "${base}/SHA256SUMS" "$sums"; then
        want="$(grep " ${name}.tar.gz\$" "$sums" | cut -d' ' -f1 || true)"
        got="$(sha256_of "$asset")"
        [ -n "$want" ] || die "SHA256SUMS has no entry for ${name}.tar.gz"
        [ "$want" = "$got" ] || die "checksum mismatch for ${name}.tar.gz"
        log_info "Checksum verified"
    else
        log_warn "SHA256SUMS not found for ${tag}; skipping verification"
    fi
    tar -xzf "$asset" -C "$WORK"
    install_binary "${WORK}/${name}/${PROGRAM}"
}

build_from_archive() {
    local url="$1" label="$2" archive="${WORK}/source.tar.gz" src
    log_info "Downloading the source of ${label}"
    fetch "$url" "$archive" || die "cannot download the source of ${label} (does it exist?)"
    ensure_rust
    mkdir -p "${WORK}/src"
    tar -xzf "$archive" -C "${WORK}/src"
    src="$(find "${WORK}/src" -mindepth 1 -maxdepth 1 -type d | head -n 1)"
    [ -f "${src}/Cargo.toml" ] || die "${label} has no Cargo.toml: it is not the Rust version of the project"
    log_info "Building ${PROGRAM} (cargo build --release); this takes a few minutes"
    (cd "$src" && cargo build --release --locked --bin "$PROGRAM" </dev/null)
    install_binary "${src}/target/release/${PROGRAM}"
}

branch_commit() {
    local out="${WORK}/commit.txt" api="https://api.github.com/repos/${REPO_SLUG}/commits/${1}" auth=()
    if command -v curl >/dev/null 2>&1; then
        [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer ${GITHUB_TOKEN}")
        curl -fsSL -H "Accept: application/vnd.github.sha" ${auth[@]+"${auth[@]}"} -o "$out" "$api" 2>/dev/null || return 0
    else
        [ -z "${GITHUB_TOKEN:-}" ] || auth=(--header="Authorization: Bearer ${GITHUB_TOKEN}")
        wget -q --header="Accept: application/vnd.github.sha" ${auth[@]+"${auth[@]}"} -O "$out" "$api" 2>/dev/null || return 0
    fi
    head -c 12 "$out"
}

# ── PATH entry ─────────────────────────────────────────────────────────
detect_shell_rc() {
    case "$(basename "${SHELL:-}")" in
        zsh) echo "${HOME}/.zshrc" ;;
        bash)
            if [ "$OS" = "Darwin" ] && [ -f "${HOME}/.bash_profile" ]; then echo "${HOME}/.bash_profile"
            else echo "${HOME}/.bashrc"
            fi ;;
        fish) echo "${HOME}/.config/fish/config.fish" ;;
        *) echo "" ;;
    esac
}

inject_path() {
    local bin_dir="${PREFIX}/bin" rc
    case ":${PATH}:" in *":${bin_dir}:"*) log_debug "${bin_dir} is already on PATH"; return ;; esac
    rc="$(detect_shell_rc)"
    if [ -z "$rc" ]; then
        log_warn "Unknown shell. Add ${bin_dir} to PATH manually: export PATH=\"${bin_dir}:\$PATH\""
        return
    fi
    if [ -f "$rc" ] && grep -qF "$SENTINEL_BEGIN" "$rc"; then
        log_info "PATH already configured in $(basename "$rc")"
        return
    fi
    mkdir -p "$(dirname "$rc")"
    local rc_name
    rc_name="$(basename "$rc")"
    {
        echo ""
        echo "$SENTINEL_BEGIN"
        if [ "$rc_name" = "config.fish" ]; then echo "set -gx PATH \"${bin_dir}\" \$PATH"
        else echo "export PATH=\"${bin_dir}:\$PATH\""
        fi
        echo "$SENTINEL_END"
    } >> "$rc"
    log_info "Added ${bin_dir} to PATH in $(basename "$rc"); open a new terminal or run: source ${rc}"
}

# branch_version <branch>   the version in that branch's VERSION file, its only source
branch_version() {
    local ver=""
    ver="$(fetch "https://raw.githubusercontent.com/${REPO_SLUG}/${1}/VERSION" -)" \
        || die "cannot read the VERSION file of branch ${1} (does it exist?)"
    ver="${ver//[[:space:]]/}"
    [ -n "$ver" ] || die "the VERSION file of branch ${1} is empty"
    printf '%s' "$ver"
}

# ── Actions ────────────────────────────────────────────────────────────
# Read-only: installs no package, writes no file and never asks for root.
do_check() {
    command -v curl >/dev/null 2>&1 || command -v wget >/dev/null 2>&1 \
        || die "--check needs curl or wget; it installs nothing"
    local cur latest label tag newest
    if [ "$MODE" = "branch" ]; then
        label="branch ${REF}"
        latest="$(branch_version "$REF")"
    else
        label="latest release"
        [ -z "$REF" ] || label="release ${REF}"
        tag="${REF:-$(latest_release_tag)}"
        require_supported "$tag"
        [ -z "$REF" ] || require_release "$tag"
        latest="${tag#v}"
    fi
    cur="$(installed_version)"
    log_info "Installed: ${cur:-none}"
    log_info "Available: ${latest} (${label})"
    if [ -z "$cur" ]; then
        log_info "${BIN_NAME} is not installed"
    elif [ "$cur" = "$latest" ]; then
        log_info "Already up to date (${cur})"
    else
        newest="$(printf '%s\n%s\n' "$cur" "$latest" | sort -V | tail -n 1)"
        if [ "$newest" = "$cur" ]; then log_info "Installed ${cur} is newer than ${latest}"
        else log_info "Update available: ${cur} -> ${latest}"
        fi
    fi
}

do_install() {
    ensure_base_tools
    local tag="" label
    if [ "$ACTION" = "update" ]; then
        [ "$MODE" = "release" ] || die "--update works with releases; to rebuild a branch run again with --main or --branch <name>"
        tag="${REF:-$(latest_release_tag)}"
        require_supported "$tag"
        local cur newest
        cur="$(installed_version)"
        if [ -z "$cur" ]; then
            log_info "${BIN_NAME} is not installed; installing ${tag}"
        elif [ "$cur" = "${tag#v}" ]; then
            log_info "Already up to date (${cur})"
            remove_previous keep-first
            return 0
        else
            newest="$(printf '%s\n%s\n' "$cur" "${tag#v}" | sort -V | tail -n 1)"
            if [ "$newest" = "$cur" ]; then
                log_info "Installed ${cur} is newer than ${tag}; nothing to do (use --release ${tag} to install it anyway)"
                return 0
            fi
            log_info "Updating ${cur} -> ${tag#v}"
        fi
        REF="$tag"
    fi
    if [ "$MODE" = "release" ]; then
        tag="${REF:-$(latest_release_tag)}"
        require_supported "$tag"
        log_info "Installing release ${tag} on ${DISTRO} (${ARCH})"
        if release_asset_supported; then
            install_release_asset "$tag"
        else
            log_warn "No prebuilt asset for ${OS}/${ARCH}${DISTRO:+ (${DISTRO})}; building ${tag} from source"
            build_from_archive "https://github.com/${REPO_SLUG}/archive/refs/tags/${tag}.tar.gz" "$tag"
        fi
    else
        label="branch ${REF}"
        log_info "Installing the latest commit of ${REF} on ${DISTRO} (${ARCH}); no release needed"
        local sha
        sha="$(branch_commit "$REF")"
        [ -z "$sha" ] || log_info "Commit ${sha}"
        build_from_archive "https://github.com/${REPO_SLUG}/archive/refs/heads/${REF}.tar.gz" "$label"
    fi
    inject_path
    if "${PREFIX}/bin/${PROGRAM}" --version; then
        log_info "Ready. Data lives in ~/.nexus_api (override with NEXUS_API_HOME)"
    else
        die "the installed binary does not run"
    fi
}

do_uninstall() {
    local target="${PREFIX}/bin/${PROGRAM}" rc
    if [ -e "$target" ]; then rm -f "$target"; log_info "Removed ${target}"; else log_info "${target} not found"; fi
    rc="$(detect_shell_rc)"
    if [ -n "$rc" ] && [ -f "$rc" ] && grep -qF "$SENTINEL_BEGIN" "$rc"; then
        sed -i.bak "/${SENTINEL_BEGIN}/,/${SENTINEL_END}/d" "$rc"
        rm -f "${rc}.bak"
        log_info "Removed the PATH entry from $(basename "$rc")"
    fi
    remove_previous
    log_info "Done. ~/.nexus_api was kept"
}

WORK=""
main() {
    parse_args "$@"
    detect_distro
    if [ "$ACTION" = "check" ]; then
        do_check
        return
    fi
    WORK="$(mktemp -d)"
    trap 'rm -rf "${WORK}"' EXIT
    log_debug "os=${OS} arch=${ARCH} distro=${DISTRO} pm=${PM} prefix=${PREFIX} mode=${MODE} ref=${REF:-latest}"
    case "$ACTION" in
        uninstall) do_uninstall ;;
        *) do_install ;;
    esac
}

main "$@"
