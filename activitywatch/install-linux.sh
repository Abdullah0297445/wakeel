#!/bin/sh
set -eu

AW_VERSION="0.14.4"
AW_SHA256_STANDARD="e4cf1090319ce8391f4e2e74912e6fa79daafc3b00e35de6ef0147a064e6ca80"
AW_SHA256_MANYLINUX="23a6aac059c243a8e229305ef82ac2b6123ec784576733c6a09b5f1e17cda416"

RELEASE_URL="https://github.com/ActivityWatch/activitywatch/releases/download/v${AW_VERSION}"
OPT_DIR="${HOME}/.local/opt"
VERSION_NAME="activitywatch-${AW_VERSION}"
VERSION_DIR="${OPT_DIR}/${VERSION_NAME}"
LINK="${OPT_DIR}/activitywatch"
AUTOSTART_FILE="${XDG_CONFIG_HOME:-${HOME}/.config}/autostart/aw-qt.desktop"
MENU_FILE="${XDG_DATA_HOME:-${HOME}/.local/share}/applications/activitywatch.desktop"
MARKER=".wakeel-install"

say() { printf '%s\n' "$*"; }
changed=no
die() { printf 'install-linux.sh: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

[ -n "${HOME:-}" ] || die "HOME is not set"
[ "$(uname -s)" = "Linux" ] || die "this script is for Linux; see the README for Windows and macOS"

arch=$(uname -m)
[ "$arch" = "x86_64" ] || die "ActivityWatch ${AW_VERSION} publishes its standard Linux build for x86_64 only, and this machine is ${arch}. See the README, section Linux on ARM."

glibc=$(getconf GNU_LIBC_VERSION 2>/dev/null | awk '{print $2}') || glibc=""
case "$glibc" in
    [0-9]*.[0-9]*) ;;
    *) die "could not read the glibc version (getconf GNU_LIBC_VERSION). ActivityWatch needs a glibc based distribution, glibc 2.28 or newer." ;;
esac
glibc_major=${glibc%%.*}
glibc_minor=${glibc#*.}
glibc_minor=${glibc_minor%%.*}

if [ "$glibc_major" -gt 2 ] || { [ "$glibc_major" -eq 2 ] && [ "$glibc_minor" -ge 35 ]; }; then
    asset="activitywatch-v${AW_VERSION}-linux-x86_64.zip"
    sha256="$AW_SHA256_STANDARD"
elif [ "$glibc_major" -eq 2 ] && [ "$glibc_minor" -ge 28 ]; then
    asset="activitywatch-v${AW_VERSION}-linux-x86_64-manylinux_2_28.zip"
    sha256="$AW_SHA256_MANYLINUX"
else
    die "glibc ${glibc} is too old; ActivityWatch ${AW_VERSION} needs 2.28 or newer"
fi
expected_marker="${asset} ${sha256}"

sha256_of() {
    if have sha256sum; then
        sha256sum "$1" | awk '{print $1}'
    elif have shasum; then
        shasum -a 256 "$1" | awk '{print $1}'
    else
        die "need sha256sum or shasum to check the download"
    fi
}

fetch() {
    if have curl; then
        curl -fL --retry 3 --proto '=https' --proto-redir '=https' --progress-bar -o "$2" "$1"
    elif have wget; then
        wget -O "$2" "$1"
    else
        die "need curl or wget to download ActivityWatch"
    fi
}

tmp=""
cleanup() { if [ -n "$tmp" ]; then rm -rf "$tmp"; fi; }
trap cleanup EXIT
trap 'exit 1' HUP INT TERM

installed_marker=""
if [ -f "${VERSION_DIR}/${MARKER}" ]; then
    installed_marker=$(cat "${VERSION_DIR}/${MARKER}")
fi

if [ -x "${VERSION_DIR}/aw-qt" ] && [ "$installed_marker" = "$expected_marker" ]; then
    say "ActivityWatch ${AW_VERSION} is already installed in ${VERSION_DIR}"
else
    if ! have unzip && ! have bsdtar; then
        die "need unzip to unpack ActivityWatch (on Debian or Ubuntu: sudo apt install unzip)"
    fi
    mkdir -p "$OPT_DIR"
    tmp=$(mktemp -d "${OPT_DIR}/.activitywatch-install.XXXXXX")

    say "Downloading ${asset}"
    fetch "${RELEASE_URL}/${asset}" "${tmp}/${asset}"
    actual=$(sha256_of "${tmp}/${asset}")
    [ "$actual" = "$sha256" ] || die "checksum mismatch for ${asset}: expected ${sha256}, got ${actual}. Nothing was installed."

    say "Unpacking into ${VERSION_DIR}"
    mkdir "${tmp}/unpacked"
    if have unzip; then
        unzip -q "${tmp}/${asset}" -d "${tmp}/unpacked"
    else
        bsdtar -xf "${tmp}/${asset}" -C "${tmp}/unpacked"
    fi
    [ -x "${tmp}/unpacked/activitywatch/aw-qt" ] || die "the download did not contain activitywatch/aw-qt; nothing was installed"
    printf '%s\n' "$expected_marker" > "${tmp}/unpacked/activitywatch/${MARKER}"

    rm -rf "$VERSION_DIR"
    mv "${tmp}/unpacked/activitywatch" "$VERSION_DIR"
    changed=yes
    say "Installed ActivityWatch ${AW_VERSION}"
fi

previous=""
if [ -L "$LINK" ]; then
    previous=$(readlink "$LINK")
elif [ -e "$LINK" ]; then
    die "${LINK} exists and is not a link; move it out of the way and run this again"
fi

if [ "$previous" = "$VERSION_NAME" ]; then
    say "${LINK} already points to ${VERSION_NAME}"
else
    ln -sfn "$VERSION_NAME" "$LINK"
    changed=yes
    say "${LINK} now points to ${VERSION_NAME}"
fi

case "$LINK" in
    *[\"\`\$\\]*) die "the install path ${LINK} contains a quote, backtick, dollar or backslash, which a desktop entry cannot start" ;;
esac

desktop_entry() {
    cat <<EOF
[Desktop Entry]
Type=Application
Name=ActivityWatch
GenericName=Time tracker
Comment=Records which apps and windows you use, and keeps it on this computer
Exec="${LINK}/aw-qt"
Icon=${LINK}/media/logo/logo.png
Terminal=false
StartupNotify=false
Categories=Utility;
Hidden=false
X-GNOME-Autostart-enabled=true
EOF
}

write_if_changed() {
    wanted=$(desktop_entry)
    if [ -f "$1" ] && [ "$(cat "$1")" = "$wanted" ]; then
        say "$2 unchanged: $1"
        return 0
    fi
    mkdir -p "$(dirname "$1")"
    printf '%s\n' "$wanted" > "$1.tmp.$$"
    mv "$1.tmp.$$" "$1"
    changed=yes
    say "$2 written: $1"
}

write_if_changed "$AUTOSTART_FILE" "Start at login entry"
write_if_changed "$MENU_FILE" "App menu entry"

running=no
if have pgrep && pgrep -u "$(id -u)" -x aw-qt >/dev/null 2>&1; then
    running=yes
fi

if [ "$running" = yes ]; then
    if [ -n "$previous" ] && [ "$previous" != "$VERSION_NAME" ]; then
        say "An older ActivityWatch is still running. Quit it from its tray icon, then start ActivityWatch from the app menu."
    else
        say "ActivityWatch is already running"
    fi
elif [ -n "${DISPLAY:-}${WAYLAND_DISPLAY:-}" ]; then
    nohup "${LINK}/aw-qt" >/dev/null 2>&1 &
    say "Started ActivityWatch"
else
    say "No desktop session here, so ActivityWatch was not started now. It starts at your next login."
fi

say ""
if [ "$changed" = no ]; then
    say "Nothing to change: ActivityWatch ${AW_VERSION} was already installed and set to start at login."
fi
if [ -n "$previous" ] && [ "$previous" != "$VERSION_NAME" ]; then
    say "The old version is still in ${OPT_DIR}/${previous}. Once the new one runs, you can delete that folder."
fi
say "Check it works: open http://localhost:5600 in a browser."
