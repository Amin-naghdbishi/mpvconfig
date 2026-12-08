#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Ultimate YouTube-Inspired MPV Player — Cross-Distribution Linux Installer
# Supports: Arch / Manjaro (pacman), Debian / Ubuntu / Mint (apt),
#           Fedora (dnf), openSUSE (zypper)
# Destination: ~/.config/mpv/
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_MPV_DIR="${SCRIPT_DIR}/mpv"

MPV_CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/mpv"
MANIFEST_FILE="${MPV_CONFIG_DIR}/.youtube-mpv-manifest"
BACKUP_PTR_FILE="${MPV_CONFIG_DIR}/.youtube-mpv-backup-path"

SKIP_DEPS=0
ASSUME_YES=0

for arg in "$@"; do
    case "$arg" in
        --skip-deps) SKIP_DEPS=1 ;;
        -y|--yes)    ASSUME_YES=1 ;;
        -h|--help)
            cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Installs the Ultimate YouTube-Inspired MPV configuration into ~/.config/mpv/.
Supports Arch Linux, Manjaro, Debian, Ubuntu, Linux Mint, Fedora, and openSUSE.

Options:
  --skip-deps   Skip system package detection/installation
  -y, --yes     Non-interactive mode (auto-confirm package manager prompts)
  -h, --help    Show this help message
EOF
            exit 0
            ;;
        *)
            echo "Error: Unknown option '$arg'. Run with --help for usage." >&2
            exit 1
            ;;
    esac
done

# --- Output helpers -----------------------------------------------------------
if [[ -t 1 ]]; then
    C_RED='\033[0;31m'
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[1;33m'
    C_BLUE='\033[0;34m'
    C_BOLD='\033[1m'
    C_RESET='\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_BOLD='' C_RESET=''
fi

info() { printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; }
ok()   { printf "${C_GREEN}[OK]${C_RESET}   %s\n" "$*"; }
warn() { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*"; }
err()  { printf "${C_RED}[ERR]${C_RESET}  %s\n" "$*" >&2; }

run_privileged() {
    if [[ "${EUID:-$(id -u)}" -eq 0 ]]; then
        "$@"
    elif command -v sudo >/dev/null 2>&1; then
        sudo "$@"
    elif command -v doas >/dev/null 2>&1; then
        doas "$@"
    else
        err "Root privileges required to run: $*"
        err "Install 'sudo' or run this installer as root, or pass --skip-deps."
        return 1
    fi
}

# --- 1. Verify source tree ----------------------------------------------------
REQUIRED_SRC=(
    "${SRC_MPV_DIR}/mpv.conf"
    "${SRC_MPV_DIR}/input.conf"
    "${SRC_MPV_DIR}/scripts/thumbfast.lua"
    "${SRC_MPV_DIR}/scripts/youtube_player/main.lua"
    "${SRC_MPV_DIR}/fonts/Roboto-Regular.ttf"
)
for req in "${REQUIRED_SRC[@]}"; do
    if [[ ! -f "${req}" ]]; then
        err "Incomplete package inside '${SCRIPT_DIR}' (missing: ${req})."
        err "Extract the full archive and run install.sh from the extracted directory."
        exit 1
    fi
done

# --- 2. Detect Linux distribution via /etc/os-release -------------------------
DISTRO_ID="unknown"
DISTRO_ID_LIKE=""
DISTRO_VER=""
DISTRO_NAME="Linux"
DISTRO_FAMILY="unknown"
PKG_MGR=""

detect_distro() {
    if [[ ! -f /etc/os-release ]]; then
        warn "/etc/os-release not found; cannot identify distribution automatically."
        return
    fi

    # shellcheck disable=SC1091
    source /etc/os-release
    DISTRO_ID="${ID:-unknown}"
    DISTRO_ID_LIKE="${ID_LIKE:-}"
    DISTRO_VER="${VERSION_ID:-}"
    DISTRO_NAME="${PRETTY_NAME:-${NAME:-${DISTRO_ID}}}"

    local id_lc="${DISTRO_ID,,}"
    local like_lc="${DISTRO_ID_LIKE,,}"

    case "${id_lc}" in
        arch|manjaro|endeavouros|cachyos|garuda|artix|arcolinux)
            DISTRO_FAMILY="arch"
            PKG_MGR="pacman"
            ;;
        debian|ubuntu|linuxmint|pop|elementary|zorin|kali|neon|lmde|mx)
            DISTRO_FAMILY="debian"
            PKG_MGR="apt"
            ;;
        fedora|nobara|rhel|centos|rocky|almalinux)
            DISTRO_FAMILY="fedora"
            PKG_MGR="dnf"
            ;;
        opensuse*|suse|sles)
            DISTRO_FAMILY="opensuse"
            PKG_MGR="zypper"
            ;;
        *)
            if [[ " ${like_lc} " == *" arch "* ]]; then
                DISTRO_FAMILY="arch"; PKG_MGR="pacman"
            elif [[ " ${like_lc} " == *" debian "* || " ${like_lc} " == *" ubuntu "* ]]; then
                DISTRO_FAMILY="debian"; PKG_MGR="apt"
            elif [[ " ${like_lc} " == *" fedora "* || " ${like_lc} " == *" rhel "* ]]; then
                DISTRO_FAMILY="fedora"; PKG_MGR="dnf"
            elif [[ " ${like_lc} " == *" suse "* || " ${like_lc} " == *" opensuse "* ]]; then
                DISTRO_FAMILY="opensuse"; PKG_MGR="zypper"
            fi
            ;;
    esac
}

detect_distro
info "Detected OS: ${DISTRO_NAME} (id=${DISTRO_ID}, version=${DISTRO_VER:-n/a}, family=${DISTRO_FAMILY})"

# --- 3. Package manager abstraction & dependency checks -----------------------
APT_UPDATED=0

is_pkg_installed() {
    local pkg="$1"
    case "${PKG_MGR}" in
        pacman) pacman -Qi "${pkg}" >/dev/null 2>&1 ;;
        apt)
            local st
            st="$(dpkg-query -W -f='${Status}' "${pkg}" 2>/dev/null || true)"
            [[ "${st}" == "install ok installed" ]]
            ;;
        dnf|zypper) rpm -q "${pkg}" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

is_pkg_available() {
    local pkg="$1"
    case "${PKG_MGR}" in
        pacman) pacman -Si "${pkg}" >/dev/null 2>&1 ;;
        apt)
            local cand
            cand="$(apt-cache policy "${pkg}" 2>/dev/null | awk '/Candidate:/ {print $2}')"
            [[ -n "${cand}" && "${cand}" != "(none)" ]]
            ;;
        dnf) dnf list --available "${pkg}" >/dev/null 2>&1 || dnf info "${pkg}" >/dev/null 2>&1 ;;
        zypper) zypper --non-interactive info "${pkg}" >/dev/null 2>&1 ;;
        *) return 1 ;;
    esac
}

install_pkg_batch() {
    local pkgs=("$@")
    [[ ${#pkgs[@]} -eq 0 ]] && return 0

    case "${PKG_MGR}" in
        pacman)
            local flags=(--needed)
            [[ "${ASSUME_YES}" -eq 1 ]] && flags+=(--noconfirm)
            run_privileged pacman -S "${flags[@]}" "${pkgs[@]}"
            ;;
        apt)
            if [[ "${APT_UPDATED}" -eq 0 ]]; then
                info "Refreshing apt package index..."
                run_privileged apt-get update
                APT_UPDATED=1
            fi
            local flags=()
            [[ "${ASSUME_YES}" -eq 1 ]] && flags+=(-y)
            run_privileged env DEBIAN_FRONTEND=noninteractive apt-get install "${flags[@]}" "${pkgs[@]}"
            ;;
        dnf)
            local flags=()
            [[ "${ASSUME_YES}" -eq 1 ]] && flags+=(-y)
            run_privileged dnf install "${flags[@]}" "${pkgs[@]}"
            ;;
        zypper)
            local flags=(--non-interactive)
            [[ "${ASSUME_YES}" -eq 1 ]] && flags=(--non-interactive)
            run_privileged zypper "${flags[@]}" install --no-recommends "${pkgs[@]}"
            ;;
        *)
            return 1
            ;;
    esac
}

resolve_role_packages() {
    # Sets RESOLVED_REQUIRED and RESOLVED_OPTIONAL arrays using distro mappings
    RESOLVED_REQUIRED=()
    RESOLVED_OPTIONAL=()

    case "${DISTRO_FAMILY}" in
        arch)
            RESOLVED_REQUIRED=(mpv ffmpeg)
            RESOLVED_OPTIONAL=(yt-dlp ttf-roboto noto-fonts)
            ;;
        debian)
            RESOLVED_REQUIRED=(mpv ffmpeg)
            RESOLVED_OPTIONAL=(yt-dlp fonts-roboto)
            if is_pkg_installed fonts-noto-core || is_pkg_available fonts-noto-core; then
                RESOLVED_OPTIONAL+=(fonts-noto-core)
            else
                RESOLVED_OPTIONAL+=(fonts-noto)
            fi
            ;;
        fedora)
            RESOLVED_REQUIRED=(mpv)
            if is_pkg_installed ffmpeg || is_pkg_available ffmpeg; then
                RESOLVED_REQUIRED+=(ffmpeg)
            else
                RESOLVED_REQUIRED+=(ffmpeg-free)
            fi
            RESOLVED_OPTIONAL=(yt-dlp google-roboto-fonts)
            if is_pkg_installed google-noto-sans-fonts || is_pkg_available google-noto-sans-fonts; then
                RESOLVED_OPTIONAL+=(google-noto-sans-fonts)
            else
                RESOLVED_OPTIONAL+=(google-noto-fonts)
            fi
            ;;
        opensuse)
            RESOLVED_REQUIRED=(mpv)
            if is_pkg_installed ffmpeg || is_pkg_available ffmpeg; then
                RESOLVED_REQUIRED+=(ffmpeg)
            elif is_pkg_installed ffmpeg-7 || is_pkg_available ffmpeg-7; then
                RESOLVED_REQUIRED+=(ffmpeg-7)
            else
                RESOLVED_REQUIRED+=(ffmpeg-4)
            fi
            RESOLVED_OPTIONAL=(yt-dlp google-roboto-fonts google-noto-fonts)
            ;;
    esac

    # Desktop-independent dialog & clipboard tools
    if ! command -v zenity >/dev/null 2>&1 && ! command -v kdialog >/dev/null 2>&1 && ! command -v yad >/dev/null 2>&1; then
        RESOLVED_OPTIONAL+=(zenity)
    fi
    if [[ -n "${WAYLAND_DISPLAY:-}" || "${XDG_SESSION_TYPE:-}" == "wayland" ]]; then
        RESOLVED_OPTIONAL+=(wl-clipboard)
    fi
}

if [[ "${SKIP_DEPS}" -eq 0 ]]; then
    if [[ -z "${PKG_MGR}" ]] || ! command -v "${PKG_MGR}" >/dev/null 2>&1; then
        err "Unsupported distribution or missing package manager (${DISTRO_NAME})."
        err "Install 'mpv', 'ffmpeg', 'yt-dlp', and 'zenity' manually, then re-run with --skip-deps."
        exit 1
    fi

    if [[ "${PKG_MGR}" == "apt" ]]; then
        # Ensure apt metadata is present before querying availability if cache is empty
        if ! apt-cache policy mpv >/dev/null 2>&1; then
            info "Updating apt cache..."
            run_privileged apt-get update
            APT_UPDATED=1
        fi
    fi

    resolve_role_packages

    MISSING_REQ=()
    for pkg in "${RESOLVED_REQUIRED[@]}"; do
        if ! is_pkg_installed "${pkg}"; then
            if is_pkg_available "${pkg}"; then
                MISSING_REQ+=("${pkg}")
            else
                err "Required package '${pkg}' is not available in configured ${PKG_MGR} repositories."
                if [[ "${DISTRO_FAMILY}" == "fedora" ]]; then
                    err "On Fedora, enable RPM Fusion Free if 'mpv' or 'ffmpeg' is missing:"
                    err "  https://rpmfusion.org/Configuration"
                elif [[ "${DISTRO_FAMILY}" == "debian" ]]; then
                    err "Check that standard distribution repositories are enabled in /etc/apt/sources.list*."
                elif [[ "${DISTRO_FAMILY}" == "opensuse" ]]; then
                    err "Ensure official OSS / Packman repositories are enabled in zypper."
                fi
                exit 1
            fi
        fi
    done

    MISSING_OPT=()
    UNAVAILABLE_OPT=()
    for pkg in "${RESOLVED_OPTIONAL[@]}"; do
        if ! is_pkg_installed "${pkg}"; then
            if is_pkg_available "${pkg}"; then
                MISSING_OPT+=("${pkg}")
            else
                UNAVAILABLE_OPT+=("${pkg}")
            fi
        fi
    done

    if [[ ${#UNAVAILABLE_OPT[@]} -gt 0 ]]; then
        warn "Optional package(s) unavailable in configured repositories: ${UNAVAILABLE_OPT[*]}"
        warn "Continuing (note: Roboto fonts are already bundled inside mpv/fonts/)."
    fi

    TO_INSTALL=("${MISSING_REQ[@]}" "${MISSING_OPT[@]}")
    if [[ ${#TO_INSTALL[@]} -gt 0 ]]; then
        info "Installing missing dependencies via ${PKG_MGR}: ${TO_INSTALL[*]}"
        if ! install_pkg_batch "${TO_INSTALL[@]}"; then
            err "Package installation via ${PKG_MGR} failed."
            exit 1
        fi
        ok "Dependencies installed."
    else
        ok "All required and optional system dependencies are already installed."
    fi
else
    warn "Skipping dependency checks and installation (--skip-deps)."
fi

# --- 4. Verify MPV installation, version & Lua support ------------------------
if ! command -v mpv >/dev/null 2>&1; then
    err "'mpv' executable was not found in PATH."
    exit 1
fi

MPV_VER_LINE="$(mpv --version | head -n 1 || true)"
MPV_VER_NUM="$(printf '%s\n' "${MPV_VER_LINE}" | sed -n 's/.*mpv \([0-9]\+\.[0-9]\+\).*/\1/p' | head -n 1)"
ok "MPV detected: ${MPV_VER_LINE}"

# Check Lua scripting support (required for youtube_player and thumbfast)
HAS_LUA=0
if mpv --list-options 2>/dev/null | grep -qiE -- '--(load-scripts|scripts?|script-opts|osc)'; then
    HAS_LUA=1
elif command -v ldd >/dev/null 2>&1 && ldd "$(command -v mpv)" 2>/dev/null | grep -qi lua; then
    HAS_LUA=1
fi
if [[ "${HAS_LUA}" -ne 1 ]]; then
    err "This build of mpv does not appear to include Lua scripting support."
    err "Install a standard distribution build of mpv with Lua/LuaJIT enabled."
    exit 1
fi

# Check whether vo=gpu-next is compiled into this distribution's MPV build
USE_GPU_FALLBACK=0
if mpv --vo=help 2>/dev/null | grep -qw "gpu-next"; then
    ok "MPV video output 'gpu-next' is supported."
else
    warn "Installed MPV (${MPV_VER_NUM:-unknown}) does not list 'gpu-next' in 'mpv --vo=help'."
    warn "Will configure 'vo=gpu' in ~/.config/mpv/mpv.conf for compatibility."
    USE_GPU_FALLBACK=1
fi

if [[ -n "${MPV_VER_NUM}" ]]; then
    MPV_MAJ="${MPV_VER_NUM%%.*}"
    MPV_MIN="${MPV_VER_NUM#*.}"
    if [[ "${MPV_MAJ}" -eq 0 && "${MPV_MIN}" -lt 34 ]]; then
        warn "MPV ${MPV_VER_NUM} is older than 0.34; some OSD features (like compute_bounds) may use fallbacks."
    fi
fi

# --- 5. Backup existing MPV configuration safely ------------------------------
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${MPV_CONFIG_DIR}.backup.${TIMESTAMP}"

if [[ -d "${MPV_CONFIG_DIR}" ]]; then
    NEED_BACKUP=0
    for rel in mpv.conf input.conf scripts/thumbfast.lua script-opts/thumbfast.conf script-opts/youtube_player.conf; do
        if [[ -e "${MPV_CONFIG_DIR}/${rel}" ]]; then
            NEED_BACKUP=1
            break
        fi
    done

    if [[ "${NEED_BACKUP}" -eq 1 && ! -f "${MANIFEST_FILE}" ]]; then
        info "Backing up existing user MPV configuration to '${BACKUP_DIR}'..."
        mkdir -p "${BACKUP_DIR}"
        cp -a "${MPV_CONFIG_DIR}/." "${BACKUP_DIR}/"
        rm -f "${BACKUP_DIR}/.youtube-mpv-manifest" "${BACKUP_DIR}/.youtube-mpv-backup-path"
        ok "Backup created at '${BACKUP_DIR}'."
    elif [[ "${NEED_BACKUP}" -eq 1 ]]; then
        info "Existing project installation detected; preserving original backup pointer."
    fi
fi

# --- 6. Install configuration, scripts & bundled fonts ------------------------
info "Installing configuration to '${MPV_CONFIG_DIR}'..."
mkdir -p "${MPV_CONFIG_DIR}/scripts" "${MPV_CONFIG_DIR}/script-opts" "${MPV_CONFIG_DIR}/fonts"
chmod 755 "${MPV_CONFIG_DIR}" "${MPV_CONFIG_DIR}/scripts" "${MPV_CONFIG_DIR}/script-opts" "${MPV_CONFIG_DIR}/fonts"

if [[ -d "${BACKUP_DIR:-}" && ! -f "${BACKUP_PTR_FILE}" ]]; then
    printf '%s\n' "${BACKUP_DIR}" > "${BACKUP_PTR_FILE}"
fi

: > "${MANIFEST_FILE}"

install_file() {
    local src="$1"
    local dst="$2"
    local mode="${3:-644}"
    mkdir -p "$(dirname "$dst")"
    cp -f "$src" "$dst"
    chmod "$mode" "$dst"
    printf '%s\n' "$dst" >> "${MANIFEST_FILE}"
}

install_file "${SRC_MPV_DIR}/mpv.conf" "${MPV_CONFIG_DIR}/mpv.conf" 644
if [[ "${USE_GPU_FALLBACK}" -eq 1 ]]; then
    sed -i 's/^vo=gpu-next$/vo=gpu/' "${MPV_CONFIG_DIR}/mpv.conf"
fi

install_file "${SRC_MPV_DIR}/input.conf" "${MPV_CONFIG_DIR}/input.conf" 644
install_file "${SRC_MPV_DIR}/scripts/thumbfast.lua" "${MPV_CONFIG_DIR}/scripts/thumbfast.lua" 644
install_file "${SRC_MPV_DIR}/script-opts/thumbfast.conf" "${MPV_CONFIG_DIR}/script-opts/thumbfast.conf" 644
install_file "${SRC_MPV_DIR}/script-opts/youtube_player.conf" "${MPV_CONFIG_DIR}/script-opts/youtube_player.conf" 644

rm -rf "${MPV_CONFIG_DIR}/scripts/youtube_player"
mkdir -p "${MPV_CONFIG_DIR}/scripts/youtube_player/lib" "${MPV_CONFIG_DIR}/scripts/youtube_player/ui"
chmod 755 "${MPV_CONFIG_DIR}/scripts/youtube_player" "${MPV_CONFIG_DIR}/scripts/youtube_player/lib" "${MPV_CONFIG_DIR}/scripts/youtube_player/ui"

while IFS= read -r -d '' f; do
    rel="${f#${SRC_MPV_DIR}/scripts/youtube_player/}"
    install_file "$f" "${MPV_CONFIG_DIR}/scripts/youtube_player/${rel}" 644
done < <(find "${SRC_MPV_DIR}/scripts/youtube_player" -type f -print0 | sort -z)

printf '%s\n' "${MPV_CONFIG_DIR}/scripts/youtube_player" >> "${MANIFEST_FILE}"

CUSTOM_FONT_COPIED=0
shopt -s nullglob
for font_file in "${SRC_MPV_DIR}/fonts/"*.ttf "${SRC_MPV_DIR}/fonts/"*.otf; do
    install_file "${font_file}" "${MPV_CONFIG_DIR}/fonts/$(basename "${font_file}")" 644
    CUSTOM_FONT_COPIED=1
done
shopt -u nullglob

if [[ "${CUSTOM_FONT_COPIED}" -eq 1 ]] && command -v fc-cache >/dev/null 2>&1; then
    fc-cache "${MPV_CONFIG_DIR}/fonts" >/dev/null 2>&1 || true
fi

# --- 7. Verify installed files & environment ----------------------------------
info "Verifying installation..."
REQUIRED_INSTALLED=(
    "${MPV_CONFIG_DIR}/mpv.conf"
    "${MPV_CONFIG_DIR}/input.conf"
    "${MPV_CONFIG_DIR}/scripts/thumbfast.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/main.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/utils.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/icons.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/ass.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/thumbs.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/dialogs.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/playlist_mgr.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/lib/screenshot.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/ui/timeline.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/ui/controls.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/ui/menu.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/ui/panels.lua"
    "${MPV_CONFIG_DIR}/scripts/youtube_player/ui/feedback.lua"
    "${MPV_CONFIG_DIR}/script-opts/thumbfast.conf"
    "${MPV_CONFIG_DIR}/script-opts/youtube_player.conf"
    "${MPV_CONFIG_DIR}/fonts/Roboto-Regular.ttf"
)

for req in "${REQUIRED_INSTALLED[@]}"; do
    if [[ ! -f "${req}" ]]; then
        err "Verification failed — missing: ${req}"
        exit 1
    fi
done

if command -v zenity >/dev/null 2>&1; then
    ok "Native file picker detected: zenity"
elif command -v kdialog >/dev/null 2>&1; then
    ok "Native file picker detected: kdialog"
elif command -v yad >/dev/null 2>&1; then
    ok "Native file picker detected: yad"
else
    warn "No dialog utility (zenity/kdialog/yad) found; playback works normally, file pickers unavailable."
fi

if command -v yt-dlp >/dev/null 2>&1; then
    ok "yt-dlp detected: $(yt-dlp --version 2>/dev/null || echo present)"
else
    warn "yt-dlp not found — streaming web URLs will be unavailable."
fi

if [[ -d "/home/stitch" && -w "/home/stitch" ]]; then
    mkdir -p "/home/stitch/Pictures/Screenshots" 2>/dev/null || true
fi
mkdir -p "${HOME}/Pictures/Screenshots" 2>/dev/null || true

printf "\n${C_GREEN}${C_BOLD}Installation complete!${C_RESET}\n"
printf "Configuration installed to: %s\n" "${MPV_CONFIG_DIR}"
if [[ -f "${BACKUP_PTR_FILE}" ]]; then
    printf "Previous configuration backup: %s\n" "$(cat "${BACKUP_PTR_FILE}")"
fi
printf "Run 'mpv <video-or-url>' whenever you are ready to watch.\n"
