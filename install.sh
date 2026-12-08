#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Ultimate YouTube-Inspired MPV Player — Arch Linux Installer
# Target destination: ~/.config/mpv/
# ==============================================================================

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_MPV_DIR="${SCRIPT_DIR}/mpv"
PKG_FILE="${SCRIPT_DIR}/dependencies/packages.txt"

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

Options:
  --skip-deps   Skip pacman dependency checks/installation
  -y, --yes     Non-interactive mode (auto-confirm pacman prompts)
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

# --- Color helpers ------------------------------------------------------------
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

info()  { printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; }
ok()    { printf "${C_GREEN}[OK]${C_RESET}   %s\n" "$*"; }
warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*"; }
err()   { printf "${C_RED}[ERR]${C_RESET}  %s\n" "$*" >&2; }

# --- 1. Verify source files ---------------------------------------------------
if [[ ! -d "${SRC_MPV_DIR}" || ! -f "${SRC_MPV_DIR}/mpv.conf" || ! -f "${SRC_MPV_DIR}/scripts/thumbfast.lua" || ! -f "${SRC_MPV_DIR}/scripts/youtube_player/main.lua" ]]; then
    err "Project source files appear incomplete inside '${SCRIPT_DIR}'."
    err "Please extract the full archive and run install.sh from the extracted directory."
    exit 1
fi

# --- 2. Detect Arch Linux -----------------------------------------------------
info "Checking operating system..."
if [[ ! -f /etc/os-release ]]; then
    err "Cannot detect OS (/etc/os-release missing). This installer targets Arch Linux."
    exit 1
fi

# shellcheck disable=SC1091
source /etc/os-release
if [[ "${ID:-}" != "arch" && "${ID_LIKE:-}" != *"arch"* ]]; then
    if [[ "${SKIP_DEPS}" -eq 0 ]]; then
        err "Detected '${PRETTY_NAME:-unknown}', which is not Arch Linux or an Arch derivative."
        err "Re-run with --skip-deps if you want to install configuration files only."
        exit 1
    else
        warn "Detected '${PRETTY_NAME:-unknown}' (non-Arch); continuing because --skip-deps was passed."
    fi
else
    ok "Detected ${PRETTY_NAME:-Arch Linux}."
fi

if [[ "${SKIP_DEPS}" -eq 0 ]] && ! command -v pacman >/dev/null 2>&1; then
    err "pacman was not found in PATH."
    exit 1
fi

# --- 3. Install required Arch packages ----------------------------------------
if [[ "${SKIP_DEPS}" -eq 0 ]]; then
    if [[ ! -f "${PKG_FILE}" ]]; then
        err "Dependency list missing: ${PKG_FILE}"
        exit 1
    fi

    mapfile -t PACKAGES < <(grep -Ev '^\s*(#|$)' "${PKG_FILE}")
    MISSING_PKGS=()
    for pkg in "${PACKAGES[@]}"; do
        if ! pacman -Qi "$pkg" >/dev/null 2>&1; then
            MISSING_PKGS+=("$pkg")
        fi
    done

    if [[ ${#MISSING_PKGS[@]} -gt 0 ]]; then
        info "Installing missing Arch packages: ${MISSING_PKGS[*]}"
        PACMAN_FLAGS=(--needed)
        if [[ "${ASSUME_YES}" -eq 1 ]]; then
            PACMAN_FLAGS+=(--noconfirm)
        fi
        if ! sudo pacman -S "${PACMAN_FLAGS[@]}" "${MISSING_PKGS[@]}"; then
            err "Failed to install required packages via pacman."
            exit 1
        fi
        ok "Packages installed successfully."
    else
        ok "All required Arch packages are already installed (${PACKAGES[*]})."
    fi
else
    warn "Skipping dependency installation (--skip-deps)."
fi

# Verify mpv binary exists
if ! command -v mpv >/dev/null 2>&1; then
    err "'mpv' executable not found in PATH after dependency step."
    exit 1
fi

# --- 4. Backup existing MPV configuration safely ------------------------------
TIMESTAMP="$(date +%Y%m%d-%H%M%S)"
BACKUP_DIR="${MPV_CONFIG_DIR}.backup.${TIMESTAMP}"

if [[ -d "${MPV_CONFIG_DIR}" ]]; then
    # Only create a fresh user backup if this project isn't already installed,
    # or back up files we are about to overwrite so user customizations are never lost.
    NEED_BACKUP=0
    for rel in mpv.conf input.conf scripts/thumbfast.lua script-opts/thumbfast.conf script-opts/youtube_player.conf; do
        if [[ -e "${MPV_CONFIG_DIR}/${rel}" ]]; then
            NEED_BACKUP=1
            break
        fi
    done

    if [[ "${NEED_BACKUP}" -eq 1 ]]; then
        info "Backing up existing MPV configuration to '${BACKUP_DIR}'..."
        mkdir -p "${BACKUP_DIR}"
        # Copy existing files without clobbering unrelated backups
        cp -a "${MPV_CONFIG_DIR}/." "${BACKUP_DIR}/"
        rm -f "${BACKUP_DIR}/.youtube-mpv-manifest" "${BACKUP_DIR}/.youtube-mpv-backup-path"
        ok "Backup created at '${BACKUP_DIR}'."
    fi
fi

# --- 5. Create directories & install files ------------------------------------
info "Installing configuration to '${MPV_CONFIG_DIR}'..."
mkdir -p "${MPV_CONFIG_DIR}/scripts" "${MPV_CONFIG_DIR}/script-opts" "${MPV_CONFIG_DIR}/fonts"
chmod 755 "${MPV_CONFIG_DIR}" "${MPV_CONFIG_DIR}/scripts" "${MPV_CONFIG_DIR}/script-opts" "${MPV_CONFIG_DIR}/fonts"

if [[ -n "${BACKUP_DIR:-}" && -d "${BACKUP_DIR}" && ! -f "${BACKUP_PTR_FILE}" ]]; then
    printf '%s\n' "${BACKUP_DIR}" > "${BACKUP_PTR_FILE}"
elif [[ -n "${BACKUP_DIR:-}" && -d "${BACKUP_DIR}" && ! -f "${MANIFEST_FILE}" ]]; then
    printf '%s\n' "${BACKUP_DIR}" > "${BACKUP_PTR_FILE}"
fi

# Record installed paths cleanly for uninstall.sh (never touch unrelated scripts)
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
install_file "${SRC_MPV_DIR}/input.conf" "${MPV_CONFIG_DIR}/input.conf" 644
install_file "${SRC_MPV_DIR}/scripts/thumbfast.lua" "${MPV_CONFIG_DIR}/scripts/thumbfast.lua" 644
install_file "${SRC_MPV_DIR}/script-opts/thumbfast.conf" "${MPV_CONFIG_DIR}/script-opts/thumbfast.conf" 644
install_file "${SRC_MPV_DIR}/script-opts/youtube_player.conf" "${MPV_CONFIG_DIR}/script-opts/youtube_player.conf" 644

# Install modular youtube_player script cleanly (remove stale files inside youtube_player only)
rm -rf "${MPV_CONFIG_DIR}/scripts/youtube_player"
mkdir -p "${MPV_CONFIG_DIR}/scripts/youtube_player/lib" "${MPV_CONFIG_DIR}/scripts/youtube_player/ui"
chmod 755 "${MPV_CONFIG_DIR}/scripts/youtube_player" "${MPV_CONFIG_DIR}/scripts/youtube_player/lib" "${MPV_CONFIG_DIR}/scripts/youtube_player/ui"

while IFS= read -r -d '' f; do
    rel="${f#${SRC_MPV_DIR}/scripts/youtube_player/}"
    install_file "$f" "${MPV_CONFIG_DIR}/scripts/youtube_player/${rel}" 644
done < <(find "${SRC_MPV_DIR}/scripts/youtube_player" -type f -print0 | sort -z)

# Record directory for clean removal in uninstall.sh
printf '%s\n' "${MPV_CONFIG_DIR}/scripts/youtube_player" >> "${MANIFEST_FILE}"

# Install any custom fonts bundled in mpv/fonts/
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

# --- 6. Verify installation ---------------------------------------------------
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
)

MISSING_VERIFY=0
for req in "${REQUIRED_INSTALLED[@]}"; do
    if [[ ! -f "$req" ]]; then
        err "Verification failed — missing: $req"
        MISSING_VERIFY=1
    fi
done

if [[ "${MISSING_VERIFY}" -ne 0 ]]; then
    exit 1
fi

MPV_VER="$(mpv --version | head -n 1 || true)"
ok "MPV detected: ${MPV_VER}"

if command -v fc-match >/dev/null 2>&1; then
    FONT_RES="$(fc-match Roboto 2>/dev/null || true)"
    ok "Roboto font match: ${FONT_RES}"
fi

if command -v yt-dlp >/dev/null 2>&1; then
    ok "yt-dlp detected: $(yt-dlp --version 2>/dev/null || echo present)"
else
    warn "yt-dlp not found — web URL playback will be unavailable."
fi

if command -v zenity >/dev/null 2>&1; then
    ok "zenity detected: native Wayland file dialogs enabled."
elif command -v kdialog >/dev/null 2>&1; then
    ok "kdialog detected: native file dialogs enabled."
else
    warn "zenity not found — install 'zenity' for native file/folder pickers."
fi

if [[ -d "/home/stitch" ]]; then
    mkdir -p "/home/stitch/Pictures/Screenshots" 2>/dev/null || true
fi
mkdir -p "${HOME}/Pictures/Screenshots" 2>/dev/null || true

printf "\n${C_GREEN}${C_BOLD}Installation complete!${C_RESET}\n"
printf "Configuration installed to: %s\n" "${MPV_CONFIG_DIR}"
if [[ -f "${BACKUP_PTR_FILE}" ]]; then
    printf "Previous configuration backup: %s\n" "$(cat "${BACKUP_PTR_FILE}")"
fi
printf "Run 'mpv <video-or-url>' whenever you are ready to watch.\n"
