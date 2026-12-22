#!/bin/sh
set -eu

AW_VERSION="0.14.4"
AW_SHA256_ARM64="a155559a68db6d696f3f0c0969802d276713413959d445985e383ffabe923f4e"
AW_SHA256_X86_64="45864bb326398e1f8c544c9279c48c2923927458cf3b196cadc06c31b0588980"

RELEASE_URL="https://github.com/ActivityWatch/activitywatch/releases/download/v${AW_VERSION}"
CASK="activitywatch"
APP_NAME="ActivityWatch.app"
AGENT_LABEL="net.activitywatch.aw-qt"
AGENT_FILE="${HOME}/Library/LaunchAgents/${AGENT_LABEL}.plist"

say() { printf '%s\n' "$*"; }
die() { printf 'install-macos.sh: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
changed=no

[ -n "${HOME:-}" ] || die "HOME is not set"
[ "$(uname -s)" = "Darwin" ] || die "this script is for macOS; see the README for Windows and Linux"

version_lt() {
    awk -v a="$1" -v b="$2" 'BEGIN {
        n = split(a, x, "."); m = split(b, y, ".")
        for (i = 1; i <= 3; i++) {
            if ((x[i] + 0) < (y[i] + 0)) exit 0
            if ((x[i] + 0) > (y[i] + 0)) exit 1
        }
        exit 1
    }'
}

app_version() {
    /usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$1/Contents/Info.plist" 2>/dev/null || true
}

find_app() {
    for dir in /Applications "${HOME}/Applications"; do
        if [ -d "${dir}/${APP_NAME}" ]; then
            printf '%s\n' "${dir}/${APP_NAME}"
            return 0
        fi
    done
    return 1
}

is_running() { pgrep -u "$(id -u)" -x aw-qt >/dev/null 2>&1; }

quit_running() {
    if is_running; then
        say "Quitting the running ActivityWatch so it can be replaced"
        pkill -TERM -u "$(id -u)" -x aw-qt || true
        i=0
        while is_running && [ "$i" -lt 20 ]; do sleep 1; i=$((i + 1)); done
        is_running && die "ActivityWatch did not quit. Quit it from its menu bar icon and run this again."
    fi
    return 0
}

app=$(find_app || true)
installed=""
[ -n "$app" ] && installed=$(app_version "$app")

brew_bin=""
if have brew; then
    brew_bin=$(command -v brew)
elif [ -x /opt/homebrew/bin/brew ]; then
    brew_bin=/opt/homebrew/bin/brew
elif [ -x /usr/local/bin/brew ]; then
    brew_bin=/usr/local/bin/brew
fi

need_install=yes
if [ -n "$installed" ] && ! version_lt "$installed" "$AW_VERSION"; then
    need_install=no
    if [ "$installed" = "$AW_VERSION" ]; then
        say "ActivityWatch ${installed} is already installed in ${app}"
    else
        say "ActivityWatch ${installed} is installed in ${app}, newer than the pinned ${AW_VERSION}; leaving it"
    fi
fi

install_from_dmg() {
    if [ "$(sysctl -n hw.optional.arm64 2>/dev/null || echo 0)" = "1" ]; then
        asset="activitywatch-v${AW_VERSION}-macos-arm64.dmg"
        sha256="$AW_SHA256_ARM64"
    else
        asset="activitywatch-v${AW_VERSION}-macos-x86_64.dmg"
        sha256="$AW_SHA256_X86_64"
    fi

    tmp=$(mktemp -d "${TMPDIR:-/tmp}/activitywatch-install.XXXXXX")
    mnt="${tmp}/mount"
    trap 'hdiutil detach "$mnt" -quiet >/dev/null 2>&1 || true; rm -rf "$tmp"' EXIT
    trap 'exit 1' HUP INT TERM

    say "Downloading ${asset}"
    curl -fL --retry 3 --proto '=https' --proto-redir '=https' --progress-bar -o "${tmp}/${asset}" "${RELEASE_URL}/${asset}"
    actual=$(shasum -a 256 "${tmp}/${asset}" | awk '{print $1}')
    [ "$actual" = "$sha256" ] || die "checksum mismatch for ${asset}: expected ${sha256}, got ${actual}. Nothing was installed."

    mkdir "$mnt"
    hdiutil attach -nobrowse -readonly -noautoopen -mountpoint "$mnt" "${tmp}/${asset}" >/dev/null
    [ -d "${mnt}/${APP_NAME}" ] || die "the disk image did not contain ${APP_NAME}; nothing was installed"

    if [ -n "$app" ]; then
        dest="$app"
    elif [ -w /Applications ]; then
        dest="/Applications/${APP_NAME}"
    else
        mkdir -p "${HOME}/Applications"
        dest="${HOME}/Applications/${APP_NAME}"
    fi
    dest_dir=$(dirname "$dest")
    [ -w "$dest_dir" ] || die "this account cannot write to ${dest_dir}, where ActivityWatch is. Ask an admin to delete ${dest}, then run this again."

    quit_running
    say "Copying ActivityWatch to ${dest}"
    rm -rf "${dest}.new"
    ditto "${mnt}/${APP_NAME}" "${dest}.new"
    rm -rf "$dest"
    mv "${dest}.new" "$dest"
    hdiutil detach "$mnt" -quiet >/dev/null 2>&1 || true
}

if [ "$need_install" = yes ]; then
    if [ -n "$brew_bin" ] && "$brew_bin" list --cask "$CASK" >/dev/null 2>&1; then
        quit_running
        say "Upgrading ActivityWatch with Homebrew"
        "$brew_bin" upgrade --cask "$CASK" || die "Homebrew could not upgrade ActivityWatch; see its message above"
    elif [ -n "$brew_bin" ] && [ -z "$app" ]; then
        say "Installing ActivityWatch with Homebrew"
        "$brew_bin" install --cask "$CASK" || die "Homebrew could not install ActivityWatch; see its message above"
    else
        install_from_dmg
    fi
    changed=yes
    app=$(find_app) || die "ActivityWatch is still not in /Applications or ~/Applications after installing"
    installed=$(app_version "$app")
    say "Installed ActivityWatch ${installed} in ${app}"
    if version_lt "$installed" "$AW_VERSION"; then
        say "Homebrew does not have ${AW_VERSION} yet. Run: brew update, then run this script again."
    fi
fi

exe="${app}/Contents/MacOS/aw-qt"
[ -x "$exe" ] || die "${exe} is missing; the app looks damaged. Delete ${app} and run this again."

xml_escape() { printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g'; }

agent=$(cat <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>KeepAlive</key>
	<false/>
	<key>Label</key>
	<string>${AGENT_LABEL}</string>
	<key>ProcessType</key>
	<string>Interactive</string>
	<key>ProgramArguments</key>
	<array>
		<string>$(xml_escape "$exe")</string>
	</array>
	<key>RunAtLoad</key>
	<true/>
</dict>
</plist>
EOF
)

if [ -f "$AGENT_FILE" ] && [ "$(cat "$AGENT_FILE")" = "$agent" ]; then
    say "Start at login unchanged: ${AGENT_FILE}"
else
    mkdir -p "$(dirname "$AGENT_FILE")"
    printf '%s\n' "$agent" > "${AGENT_FILE}.tmp.$$"
    plutil -lint "${AGENT_FILE}.tmp.$$" >/dev/null || die "wrote an invalid LaunchAgent; nothing was changed"
    mv "${AGENT_FILE}.tmp.$$" "$AGENT_FILE"
    changed=yes
    say "Start at login written: ${AGENT_FILE}"
fi

if is_running; then
    say "ActivityWatch is already running"
else
    open "$app"
    say "Started ActivityWatch"
fi

say ""
if [ "$changed" = no ]; then
    say "Nothing to change: ActivityWatch ${installed} was already installed and set to start at login."
fi
say "Check it works: open http://localhost:5600 in a browser."
say "The first time it runs, macOS asks to give ActivityWatch Accessibility access. Allow it in"
say "System Settings, Privacy & Security, Accessibility, or only app names are recorded, not window titles."
