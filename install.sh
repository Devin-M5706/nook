#!/usr/bin/env bash
# Nook installer.
#
#   curl -fsSL https://raw.githubusercontent.com/Devin-M5706/nook/main/install.sh | bash
#
# Re-running the same command installs the newest version over the old one.
#
# Options (pass after `bash -s --` when piping, e.g. `... | bash -s -- --uninstall`):
#   --update         same as no option: install the newest version
#   --uninstall      quit Nook, remove the app and its settings
#   -h, --help       show this help
#
# Environment:
#   NOOK_VERSION=v0.2.0      install a specific release instead of the latest
#   NOOK_INSTALL_DIR=<dir>   install into <dir> instead of /Applications (or ~/Applications)
#   NOOK_ZIP_URL=<url>       download Nook.zip from here (file:// works; used for testing)
#   NOOK_NO_LAUNCH=1         don't quit or open the app (used for testing)
#   NOOK_KEEP_SETTINGS=1     with --uninstall, leave Nook's preferences alone
#
# No sudo, no dependencies beyond what ships with macOS.
set -euo pipefail

REPO="Devin-M5706/nook"
APP_NAME="Nook"
BUNDLE_ID="io.github.devin-m5706.nook"
MIN_MACOS=14

# --- output -----------------------------------------------------------------------

if [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; then
  BOLD=$'\033[1m'; DIM=$'\033[2m'; RED=$'\033[31m'; GREEN=$'\033[32m'; RESET=$'\033[0m'
else
  BOLD=""; DIM=""; RED=""; GREEN=""; RESET=""
fi
say()  { printf '%s\n' "$*"; }
step() { printf '%s==>%s %s\n' "$BOLD" "$RESET" "$*"; }
ok()   { printf '%s✓%s %s\n' "$GREEN" "$RESET" "$*"; }
die()  { printf '%serror:%s %s\n' "$RED" "$RESET" "$*" >&2; exit 1; }

usage() {
  cat <<EOF
Install Nook, the notch island for Spotify and AirPods.

  curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash
  curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash -s -- --uninstall

Re-running the install command (or passing --update) installs the newest version.
Environment: NOOK_VERSION=v0.2.0 pins a release; NOOK_INSTALL_DIR=<dir> installs elsewhere.
EOF
}

# --- checks -----------------------------------------------------------------------

check_macos() {
  [ "$(uname -s)" = "Darwin" ] || die "Nook is a macOS app; this machine is running $(uname -s)."
  local version major
  version="$(sw_vers -productVersion)"
  major="${version%%.*}"
  if [ "$major" -lt "$MIN_MACOS" ]; then
    die "Nook needs macOS $MIN_MACOS (Sonoma) or later; this Mac has macOS $version.
       Update in System Settings > General > Software Update, then run this again."
  fi
}

# Real developer tools, not the /usr/bin stubs that pop up an "install tools" dialog.
have_dev_tools() {
  xcode-select -p >/dev/null 2>&1 && command -v swift >/dev/null 2>&1 \
    && command -v git >/dev/null 2>&1
}

# --- where things go --------------------------------------------------------------

# /Applications if we can write to it without sudo, otherwise ~/Applications.
install_dir() {
  if [ -n "${NOOK_INSTALL_DIR:-}" ]; then
    printf '%s' "$NOOK_INSTALL_DIR"
  elif [ -w /Applications ]; then
    printf '%s' "/Applications"
  else
    printf '%s' "$HOME/Applications"
  fi
}

zip_url() {
  if [ -n "${NOOK_ZIP_URL:-}" ]; then
    printf '%s' "$NOOK_ZIP_URL"
  elif [ -n "${NOOK_VERSION:-}" ]; then
    printf 'https://github.com/%s/releases/download/%s/%s.zip' "$REPO" "$NOOK_VERSION" "$APP_NAME"
  else
    printf 'https://github.com/%s/releases/latest/download/%s.zip' "$REPO" "$APP_NAME"
  fi
}

# --- app lifecycle ----------------------------------------------------------------

quit_nook() {
  [ -n "${NOOK_NO_LAUNCH:-}" ] && return 0
  # Only ask when it's running: `quit app` on a stopped app can launch it first.
  pgrep -x "$APP_NAME" >/dev/null 2>&1 || return 0
  step "Quitting the running $APP_NAME"
  osascript -e "quit app \"$APP_NAME\"" >/dev/null 2>&1 || true
  local _
  for _ in 1 2 3 4 5 6 7 8 9 10; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || return 0
    sleep 0.5
  done
  pkill -x "$APP_NAME" 2>/dev/null || true
  sleep 0.5
}

# Does this binary run natively here? Releases are built on Apple silicon runners.
runs_here() {
  local bin="$1/Contents/MacOS/$APP_NAME" arch
  arch="$(uname -m)"
  file "$bin" 2>/dev/null | grep -q "$arch"
}

# --- getting a Nook.app -----------------------------------------------------------

# Downloads and unpacks the release into $1. Returns non-zero if there is no release.
download_release() {
  local work="$1" url
  url="$(zip_url)"
  step "Downloading $url"
  if ! curl -fL --progress-bar --retry 2 -o "$work/$APP_NAME.zip" "$url"; then
    return 1
  fi
  ditto -x -k "$work/$APP_NAME.zip" "$work/unzipped" \
    || die "The download isn't a valid zip. Try again, or grab it from https://github.com/$REPO/releases"
  [ -d "$work/unzipped/$APP_NAME.app" ] || die "The zip doesn't contain $APP_NAME.app."
  APP_SRC="$work/unzipped/$APP_NAME.app"
}

# Clones the repo into $1 and builds dist/Nook.app with scripts/bundle.sh.
build_from_source() {
  local work="$1" ref=()
  [ -n "${NOOK_VERSION:-}" ] && ref=(--branch "$NOOK_VERSION")
  step "Building from source (a minute or two)"
  git clone --quiet --depth 1 ${ref[@]+"${ref[@]}"} "https://github.com/$REPO.git" "$work/src" \
    || die "Couldn't clone https://github.com/$REPO."
  (cd "$work/src" && ./scripts/bundle.sh release) || die "The build failed; see the output above."
  APP_SRC="$work/src/dist/$APP_NAME.app"
}

# --- commands ---------------------------------------------------------------------

install_nook() {
  check_macos

  local work dest
  work="$(mktemp -d "${TMPDIR:-/tmp}/nook-install.XXXXXX")"
  # shellcheck disable=SC2064  # expand $work now, while it's set
  trap "rm -rf '$work'" EXIT
  APP_SRC=""

  if ! download_release "$work"; then
    if [ -n "${NOOK_ZIP_URL:-}" ]; then
      die "Couldn't download $NOOK_ZIP_URL."
    elif have_dev_tools; then
      say "${DIM}No release download found${NOOK_VERSION:+ for $NOOK_VERSION}; building it instead.${RESET}"
      build_from_source "$work"
    else
      die "No release download found${NOOK_VERSION:+ for $NOOK_VERSION}, and building from
       source needs Apple's Command Line Tools. Either:
         - install them with: xcode-select --install   then run this again, or
         - download Nook.zip from https://github.com/$REPO/releases"
    fi
  elif ! runs_here "$APP_SRC"; then
    if have_dev_tools; then
      say "${DIM}The release isn't built for $(uname -m); building it for this Mac instead.${RESET}"
      build_from_source "$work"
    else
      die "The release isn't built for this Mac's processor ($(uname -m)). Install the Command
       Line Tools (xcode-select --install) and run this again to build it locally."
    fi
  fi

  dest="$(install_dir)"
  mkdir -p "$dest"
  quit_nook

  step "Installing to $dest/$APP_NAME.app"
  rm -rf "${dest:?}/$APP_NAME.app"
  ditto "$APP_SRC" "$dest/$APP_NAME.app"
  # curl doesn't set the quarantine flag, but a browser-downloaded zip would. Clearing it
  # avoids the "can't be opened" dialog for this ad-hoc signed build.
  xattr -dr com.apple.quarantine "$dest/$APP_NAME.app" 2>/dev/null || true
  # Make Finder and the Dock pick up a changed icon instead of showing a cached one.
  touch "$dest/$APP_NAME.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "$dest/$APP_NAME.app" >/dev/null 2>&1 || true
  ok "Installed $APP_NAME"

  if [ -z "${NOOK_NO_LAUNCH:-}" ]; then
    open "$dest/$APP_NAME.app"
  fi

  say ""
  say "${BOLD}Next:${RESET}"
  say "  1. When macOS asks \"Nook wants to control Spotify\", click Allow."
  say "     Missed it? System Settings > Privacy & Security > Automation > Nook > Spotify."
  say "  2. Nook lives in the menu bar (capsule icon): Settings, launch at login, Quit."
  say "  3. Hover the notch while music plays to open the player."
  say ""
  say "${DIM}From v0.4 on, Nook updates itself: menu-bar menu > Check for Updates…${RESET}"
  say "${DIM}Running Alcove or another notch app? Quit it: only one app can own the notch.${RESET}"
  say "${DIM}Uninstall any time: curl -fsSL https://raw.githubusercontent.com/$REPO/main/install.sh | bash -s -- --uninstall${RESET}"
}

uninstall_nook() {
  local dirs=() d removed=0
  if [ -n "${NOOK_INSTALL_DIR:-}" ]; then
    dirs=("$NOOK_INSTALL_DIR")
  else
    dirs=("/Applications" "$HOME/Applications")
  fi

  quit_nook
  for d in "${dirs[@]}"; do
    if [ -d "$d/$APP_NAME.app" ]; then
      rm -rf "${d:?}/$APP_NAME.app" || die "Couldn't remove $d/$APP_NAME.app (permissions?)."
      ok "Removed $d/$APP_NAME.app"
      removed=1
    fi
  done
  [ "$removed" -eq 1 ] || say "No $APP_NAME.app found in ${dirs[*]}."

  if [ -z "${NOOK_KEEP_SETTINGS:-}" ]; then
    if defaults delete "$BUNDLE_ID" >/dev/null 2>&1; then
      ok "Removed settings ($BUNDLE_ID)"
    fi
  fi
  say "Nook is uninstalled. The Automation permission entry, if any, can be removed in"
  say "System Settings > Privacy & Security > Automation."
}

main() {
  case "${1:-}" in
    ""|--update) install_nook ;;
    --uninstall) uninstall_nook ;;
    -h|--help)   usage ;;
    *)           die "Unknown option: $1 (try --help)" ;;
  esac
}

main "$@"
