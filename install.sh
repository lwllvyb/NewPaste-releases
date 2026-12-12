#!/usr/bin/env bash
set -euo pipefail

# One-click macOS installer / upgrader for NewPaste.
# Works directly via:
#   curl -fsSL https://raw.githubusercontent.com/lwllvyb/NewPaste-releases/main/install.sh | bash
# Or locally from the repo:
#   ./scripts/install.sh --local [--build] [--no-launch]

RELEASE_REPO="lwllvyb/NewPaste-releases"
ARCH="arm64"
MANIFEST_URL="https://github.com/${RELEASE_REPO}/releases/latest/download/update-darwin-${ARCH}.json"
APP_NAME="NewPaste.app"
DEFAULT_UPDATE_KEY_FILE="${HOME}/Library/Application Support/mygo/update-keys/mygo-update.key"

MODE="remote"
DO_BUILD=0
LAUNCH=1

usage() {
  cat <<'EOF'
Usage:
  install.sh [options]

Options:
  --local       Install from local build/darwin-arm64/NewPaste.app instead of GitHub Releases
  --build       Build with 'mygo build -platform darwin/arm64' first (implies --local)
  --no-launch   Do not open NewPaste.app after installing
  -h, --help    Show this help message

Environment:
  NEWPASTE_INSTALL_DIR  Override destination Applications directory (default: /Applications if writable, else ~/Applications)
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --local) MODE="local" ;;
    --build)
      MODE="local"
      DO_BUILD=1
      ;;
    --no-launch) LAUNCH=0 ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "error: unknown option '$1'" >&2
      usage
      exit 1
      ;;
  esac
  shift
done

choose_install_dir() {
  if [[ -n "${NEWPASTE_INSTALL_DIR:-}" ]]; then
    mkdir -p "${NEWPASTE_INSTALL_DIR}"
    printf '%s\n' "${NEWPASTE_INSTALL_DIR}"
    return
  fi
  if [[ -d "/Applications" && -w "/Applications" ]]; then
    printf '%s\n' "/Applications"
    return
  fi
  mkdir -p "${HOME}/Applications"
  printf '%s\n' "${HOME}/Applications"
}

TMP_DIR=""
cleanup() {
  if [[ -n "${TMP_DIR}" && -d "${TMP_DIR}" ]]; then
    rm -rf "${TMP_DIR}"
  fi
}
trap cleanup EXIT

SOURCE_APP=""
INSTALLED_VER="local"

if [[ "${MODE}" == "local" ]]; then
  SCRIPT_PATH="${BASH_SOURCE[0]:-}"
  if [[ -z "${SCRIPT_PATH}" || ! -f "${SCRIPT_PATH}" ]]; then
    echo "error: --local requires running scripts/install.sh from the repository" >&2
    exit 1
  fi
  APP_DIR="$(cd "$(dirname "${SCRIPT_PATH}")/.." && pwd)"

  if (( DO_BUILD )); then
    if [[ -z "${MYGO_UPDATER_PRIVATE_KEY:-}" && -f "${DEFAULT_UPDATE_KEY_FILE}" ]]; then
      MYGO_UPDATER_PRIVATE_KEY="$(cat "${DEFAULT_UPDATE_KEY_FILE}")"
      export MYGO_UPDATER_PRIVATE_KEY
    fi
    echo "==> Building NewPaste (${ARCH})..."
    (
      cd "${APP_DIR}"
      ./node_modules/.bin/mygo build -platform "darwin/${ARCH}"
    )
  fi

  SOURCE_APP="${APP_DIR}/build/darwin-${ARCH}/${APP_NAME}"
  [[ -d "${SOURCE_APP}" ]] || {
    echo "error: local bundle not found at ${SOURCE_APP} (pass --build to compile first)" >&2
    exit 1
  }
  INSTALLED_VER="$(plutil -extract CFBundleShortVersionString raw "${SOURCE_APP}/Contents/Info.plist" 2>/dev/null || echo "local")"
else
  if [[ "$(uname -s)" != "Darwin" || "$(uname -m)" != "arm64" ]]; then
    echo "error: this installer currently targets Apple Silicon macOS (darwin/arm64)" >&2
    exit 1
  fi

  TMP_DIR="$(mktemp -d -t newpaste-install.XXXXXX)"
  MANIFEST_FILE="${TMP_DIR}/update-darwin-${ARCH}.json"

  echo "==> Checking latest release on ${RELEASE_REPO}..."
  curl -fsSL "${MANIFEST_URL}" -o "${MANIFEST_FILE}"
  VERSION="$(plutil -extract version raw "${MANIFEST_FILE}")"
  ARCHIVE_URL="$(plutil -extract url raw "${MANIFEST_FILE}")"
  ARCHIVE_NAME="$(basename "${ARCHIVE_URL}")"
  ARCHIVE_PATH="${TMP_DIR}/${ARCHIVE_NAME}"
  SUMS_URL="https://github.com/${RELEASE_REPO}/releases/download/v${VERSION}/SHA256SUMS.txt"
  SUMS_FILE="${TMP_DIR}/SHA256SUMS.txt"

  echo "==> Downloading NewPaste v${VERSION}..."
  curl -fsSL "${ARCHIVE_URL}" -o "${ARCHIVE_PATH}"
  curl -fsSL "${SUMS_URL}" -o "${SUMS_FILE}"

  echo "==> Verifying SHA-256 checksum..."
  EXPECTED_LINE="$(grep -F "${ARCHIVE_NAME}" "${SUMS_FILE}" | head -n 1 || true)"
  if [[ -z "${EXPECTED_LINE}" ]]; then
    echo "error: checksum entry for ${ARCHIVE_NAME} not found in SHA256SUMS.txt" >&2
    exit 1
  fi
  (
    cd "${TMP_DIR}"
    printf '%s\n' "${EXPECTED_LINE}" | shasum -a 256 -c -
  )

  UNPACK_DIR="${TMP_DIR}/unpack"
  mkdir -p "${UNPACK_DIR}"
  tar -xzf "${ARCHIVE_PATH}" -C "${UNPACK_DIR}"
  SOURCE_APP="${UNPACK_DIR}/${APP_NAME}"
  [[ -d "${SOURCE_APP}" ]] || {
    echo "error: archive did not contain ${APP_NAME}" >&2
    exit 1
  }
  INSTALLED_VER="v${VERSION}"
fi

echo "==> Verifying code signature..."
codesign --verify --deep --strict "${SOURCE_APP}"

INSTALL_DIR="$(choose_install_dir)"
DEST_APP="${INSTALL_DIR}/${APP_NAME}"
BACKUP_APP="${INSTALL_DIR}/.${APP_NAME}.bak.$$"

if pgrep -x "NewPaste" >/dev/null 2>&1; then
  echo "==> Stopping running NewPaste..."
  osascript -e 'tell application "NewPaste" to quit' >/dev/null 2>&1 || true
  for _ in $(seq 1 30); do
    pgrep -x "NewPaste" >/dev/null 2>&1 || break
    sleep 0.1
  done
  if pgrep -x "NewPaste" >/dev/null 2>&1; then
    pkill -x "NewPaste" >/dev/null 2>&1 || true
    sleep 0.2
  fi
fi

echo "==> Installing NewPaste (${INSTALLED_VER}) to ${DEST_APP}..."
if [[ -e "${DEST_APP}" ]]; then
  rm -rf "${BACKUP_APP}"
  mv "${DEST_APP}" "${BACKUP_APP}"
fi

if ditto "${SOURCE_APP}" "${DEST_APP}"; then
  rm -rf "${BACKUP_APP}"
  xattr -dr com.apple.quarantine "${DEST_APP}" 2>/dev/null || true
else
  echo "error: failed to install ${DEST_APP}; restoring previous bundle..." >&2
  rm -rf "${DEST_APP}"
  if [[ -e "${BACKUP_APP}" ]]; then
    mv "${BACKUP_APP}" "${DEST_APP}"
  fi
  exit 1
fi

if (( LAUNCH )); then
  echo "==> Launching NewPaste..."
  open -a "${DEST_APP}"
fi

echo "Done! Installed NewPaste (${INSTALLED_VER}) at ${DEST_APP}"
