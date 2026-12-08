#!/usr/bin/env bash
set -euo pipefail

# ==============================================================================
# Ultimate YouTube-Inspired MPV Player — Uninstaller
# Safely removes only files belonging to this project and offers backup restore.
# ==============================================================================

MPV_CONFIG_DIR="${XDG_CONFIG_HOME:-${HOME}/.config}/mpv"
MANIFEST_FILE="${MPV_CONFIG_DIR}/.youtube-mpv-manifest"
BACKUP_PTR_FILE="${MPV_CONFIG_DIR}/.youtube-mpv-backup-path"

ASSUME_YES=0
RESTORE_BACKUP=""

for arg in "$@"; do
    case "$arg" in
        -y|--yes)       ASSUME_YES=1 ;;
        --restore)      RESTORE_BACKUP="yes" ;;
        --no-restore)   RESTORE_BACKUP="no" ;;
        -h|--help)
            cat <<EOF
Usage: $(basename "$0") [OPTIONS]

Removes the Ultimate YouTube-Inspired MPV configuration from ~/.config/mpv/
while preserving any unrelated user scripts or settings.

Options:
  -y, --yes       Skip confirmation prompt before removal
  --restore       Automatically restore previous backup if available
  --no-restore    Do not restore previous backup
  -h, --help      Show this help message
EOF
            exit 0
            ;;
        *)
            echo "Error: Unknown option '$arg'. Run with --help for usage." >&2
            exit 1
            ;;
    esac
done

if [[ -t 1 ]]; then
    C_RED='\033[0;31m'
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[1;33m'
    C_BLUE='\033[0;34m'
    C_RESET='\033[0m'
else
    C_RED='' C_GREEN='' C_YELLOW='' C_BLUE='' C_RESET=''
fi

info() { printf "${C_BLUE}[INFO]${C_RESET} %s\n" "$*"; }
ok()   { printf "${C_GREEN}[OK]${C_RESET}   %s\n" "$*"; }
warn() { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*"; }

if [[ ! -d "${MPV_CONFIG_DIR}" ]]; then
    warn "No MPV configuration directory found at '${MPV_CONFIG_DIR}'. Nothing to remove."
    exit 0
fi

DEFAULT_TARGETS=(
    "${MPV_CONFIG_DIR}/mpv.conf"
    "${MPV_CONFIG_DIR}/input.conf"
    "${MPV_CONFIG_DIR}/scripts/thumbfast.lua"
    "${MPV_CONFIG_DIR}/script-opts/thumbfast.conf"
    "${MPV_CONFIG_DIR}/script-opts/youtube_player.conf"
    "${MPV_CONFIG_DIR}/scripts/youtube_player"
)

TARGETS=()
if [[ -f "${MANIFEST_FILE}" ]]; then
    while IFS= read -r line; do
        [[ -n "$line" ]] || continue
        # Safety check: only allow paths inside MPV_CONFIG_DIR
        if [[ "$line" == "${MPV_CONFIG_DIR}/"* ]]; then
            TARGETS+=("$line")
        fi
    done < "${MANIFEST_FILE}"
else
    warn "Manifest not found; targeting known project files only."
    TARGETS=("${DEFAULT_TARGETS[@]}")
fi

echo "The following project files/directories will be removed:"
FOUND_ANY=0
for t in "${TARGETS[@]}"; do
    if [[ -e "$t" ]]; then
        echo "  - $t"
        FOUND_ANY=1
    fi
done
echo "Unrelated scripts and user files in '${MPV_CONFIG_DIR}' will NOT be touched."

if [[ "${FOUND_ANY}" -eq 0 ]]; then
    warn "No installed project files found."
else
    if [[ "${ASSUME_YES}" -eq 0 ]]; then
        read -r -p "Proceed with removal? [y/N] " reply
        if [[ ! "$reply" =~ ^[Yy]$ ]]; then
            info "Uninstallation cancelled."
            exit 0
        fi
    fi

    # Remove files first, then project directories
    for t in "${TARGETS[@]}"; do
        if [[ -f "$t" || -L "$t" ]]; then
            rm -f "$t"
        fi
    done
    if [[ -d "${MPV_CONFIG_DIR}/scripts/youtube_player" ]]; then
        rm -rf "${MPV_CONFIG_DIR}/scripts/youtube_player"
    fi
    ok "Project files removed."
fi

rm -f "${MANIFEST_FILE}"

# Offer to restore backup if present
BACKUP_TO_RESTORE=""
if [[ -f "${BACKUP_PTR_FILE}" ]]; then
    CANDIDATE="$(cat "${BACKUP_PTR_FILE}")"
    if [[ -d "${CANDIDATE}" ]]; then
        BACKUP_TO_RESTORE="${CANDIDATE}"
    fi
fi

if [[ -n "${BACKUP_TO_RESTORE}" ]]; then
    echo ""
    info "Found previous configuration backup: '${BACKUP_TO_RESTORE}'"
    DO_RESTORE=0
    if [[ "${RESTORE_BACKUP}" == "yes" ]]; then
        DO_RESTORE=1
    elif [[ "${RESTORE_BACKUP}" == "no" ]]; then
        DO_RESTORE=0
    elif [[ "${ASSUME_YES}" -eq 0 ]]; then
        read -r -p "Restore previous backup to '${MPV_CONFIG_DIR}'? [y/N] " r_reply
        if [[ "$r_reply" =~ ^[Yy]$ ]]; then
            DO_RESTORE=1
        fi
    fi

    if [[ "${DO_RESTORE}" -eq 1 ]]; then
        cp -a "${BACKUP_TO_RESTORE}/." "${MPV_CONFIG_DIR}/"
        ok "Previous configuration restored from '${BACKUP_TO_RESTORE}'."
    fi
fi

rm -f "${BACKUP_PTR_FILE}"
ok "Uninstall complete."
