#!/bin/sh
# Install VHSify on GNU/Linux or macOS with one command:
#
#   curl -fsSL https://evilchuck666.github.io/VHSify/install.sh | sh
#   wget -qO- https://evilchuck666.github.io/VHSify/install.sh | sh
#
# What it installs:
#   GNU/Linux, Arch and derivatives  a vhsify pacman package, built with makepkg from
#                                    packaging/arch/PKGBUILD; pacman also installs
#                                    FFmpeg and SoX
#   GNU/Linux, other distributions   the release's vhsify.sh as ~/.local/bin/vhsify,
#                                    plus an application menu entry
#   macOS (Intel or Apple Silicon)   the release's vhsify.sh as ~/.local/bin/vhsify,
#                                    plus ~/Applications/VHSify.app
#
# The menu entry and the app open a terminal that asks for a video (drag it onto the
# window) and stays open until you press Enter. Run this again to update. Windows uses
# install.ps1 instead.

set -eu

REPO="Evilchuck666/VHSify"
RELEASES="https://github.com/$REPO/releases"
RAW="https://raw.githubusercontent.com/$REPO"
PACKAGE="vhsify"
BIN_DIR="$HOME/.local/bin"
DATA_DIR="${XDG_DATA_HOME:-$HOME/.local/share}"
SHARE_DIR="$DATA_DIR/vhsify"
MACOS_APP="$HOME/Applications/VHSify.app"

WORKDIR=""

# --------------------------------------------------------------------------------------
# Common helpers
# --------------------------------------------------------------------------------------

say() {
    printf '==> %s\n' "$*"
}

warn() {
    printf 'warning: %s\n' "$*" >&2
}

die() {
    printf 'error: %s\n' "$*" >&2
    exit 1
}

has() {
    command -v "$1" >/dev/null 2>&1
}

# download URL DEST: save a file with curl or wget, whichever the system has.
download() {
    if has curl; then
        curl -fsSL --retry 3 -o "$2" "$1"
    elif has wget; then
        wget -q -O "$2" "$1"
    else
        die "Install curl or wget first."
    fi
}

# fetch_text URL: print a small text resource.
fetch_text() {
    if has curl; then
        curl -fsSL --retry 3 "$1"
    elif has wget; then
        wget -q -O - "$1"
    else
        die "Install curl or wget first."
    fi
}

# download_repo_file VERSION PATH DEST: a file of this repository at the release's tag,
# or from main when that tag predates the file.
download_repo_file() {
    download "$RAW/v$1/$2" "$3" 2>/dev/null || download "$RAW/main/$2" "$3"
}

# latest_version: the version of the latest GitHub release, without the v.
# releases/latest redirects to releases/tag/vX.Y.Z. Unlike the GitHub API, that has no
# per-IP limit for anonymous requests, which shared IPs (offices, CI) run into.
latest_version() {
    if has curl; then
        tag_url=$(curl -fsSLI -o /dev/null -w '%{url_effective}' "$RELEASES/latest" 2>/dev/null) ||
            tag_url=""
        case "$tag_url" in
            */releases/tag/*)
                printf '%s' "${tag_url##*/releases/tag/}" | sed 's/^v//'
                return 0
                ;;
        esac
    fi
    fetch_text "https://api.github.com/repos/$REPO/releases/latest" |
        sed -n 's/^[[:space:]]*"tag_name":[[:space:]]*"v\{0,1\}\([^"]*\)".*/\1/p' |
        head -n 1
}

make_workdir() {
    WORKDIR=$(mktemp -d 2>/dev/null || mktemp -d -t vhsify)
    trap 'rm -rf "$WORKDIR"' EXIT
    trap 'exit 130' INT TERM
}

# When this script comes through a pipe, its stdin is the script itself, so commands
# that ask questions read the terminal instead. Without one (CI), they must not ask.
tty_available() {
    # A subshell: a failed redirection must not stop this script.
    (true </dev/tty) 2>/dev/null
}

# run_interactive COMMAND...: run a command that may ask the user something.
run_interactive() {
    if tty_available; then
        "$@" </dev/tty
    else
        "$@"
    fi
}

# confirm_flag: --noconfirm for pacman-style tools when nobody can answer.
confirm_flag() {
    if tty_available; then
        printf ''
    else
        printf '%s' '--noconfirm'
    fi
}

os_release_value() {
    [ -r /etc/os-release ] || return 0
    # shellcheck disable=SC1091
    (. /etc/os-release && eval "printf '%s' \"\${$1:-}\"")
}

sha256_of() {
    if has sha256sum; then
        sha256sum "$1" | awk '{ print $1 }'
    else
        shasum -a 256 "$1" | awk '{ print $1 }'
    fi
}

# release_checksum PACKAGE: its checksum in the latest release's SHA256SUMS.txt, which
# this downloads once. Call it outside $(...), so that die stops the script.
CHECKSUM=""
release_checksum() {
    if [ ! -f "$WORKDIR/SHA256SUMS.txt" ]; then
        download "$RELEASES/latest/download/SHA256SUMS.txt" "$WORKDIR/SHA256SUMS.txt"
    fi
    CHECKSUM=$(awk -v name="$1" '$2 == name || $2 == "*" name { print $1 }' "$WORKDIR/SHA256SUMS.txt")
    [ -n "$CHECKSUM" ] || die "SHA256SUMS.txt has no checksum for $1."
}

# download_release PACKAGE: download the latest release's package, check it against
# SHA256SUMS.txt and extract it into $WORKDIR.
download_release() {
    say "Downloading $1"
    download "$RELEASES/latest/download/$1" "$WORKDIR/$1"
    release_checksum "$1"
    [ "$(sha256_of "$WORKDIR/$1")" = "$CHECKSUM" ] || die "Checksum mismatch for $1; try again."
    tar -xzf "$WORKDIR/$1" -C "$WORKDIR"
}

# script_version FILE: the VERSION that vhsify.sh declares.
script_version() {
    sed -n 's/^VERSION="\([^"]*\)".*/\1/p' "$1" | head -n 1
}

# install_script DIR VERSION: vhsify.sh from the extracted package DIR as
# ~/.local/bin/vhsify, its documents and the launcher in ~/.local/share/vhsify.
install_script() {
    mkdir -p "$BIN_DIR" "$SHARE_DIR"
    cp "$1/vhsify.sh" "$BIN_DIR/vhsify.new"
    chmod 755 "$BIN_DIR/vhsify.new"
    mv -f "$BIN_DIR/vhsify.new" "$BIN_DIR/vhsify"
    # Packages before 1.1.1 have no TECHNICAL_GUIDE.md.
    for doc in README.md TECHNICAL_GUIDE.md LICENSE; do
        if [ -f "$1/$doc" ]; then cp "$1/$doc" "$SHARE_DIR/"; fi
    done
    download_repo_file "$2" packaging/vhsify-session "$SHARE_DIR/vhsify-session" ||
        die "Could not download the launcher (packaging/vhsify-session)."
    chmod 755 "$SHARE_DIR/vhsify-session"
    say "Installed $BIN_DIR/vhsify"
}

# The command lives in ~/.local/bin; say so if PATH lacks it.
check_path() {
    case ":$PATH:" in
        *":$BIN_DIR:"*) return 0 ;;
    esac
    case "${SHELL:-}" in
        */zsh) profile="$HOME/.zprofile" ;;
        */bash) profile="$HOME/.bashrc" ;;
        *) profile="$HOME/.profile" ;;
    esac
    warn "$BIN_DIR is not in your PATH, so the vhsify command won't be found. Add it with:"
    warn "  echo 'export PATH=\"\$HOME/.local/bin:\$PATH\"' >> $profile"
    warn "and open a new terminal. The application shortcut works without it."
}

# missing_tools: which of FFmpeg, ffprobe and SoX the system lacks.
missing_tools() {
    missing=""
    for tool in ffmpeg ffprobe sox; do
        has "$tool" || missing="$missing $tool"
    done
    printf '%s' "${missing# }"
}

# --------------------------------------------------------------------------------------
# GNU/Linux: all distributions
# --------------------------------------------------------------------------------------

linux_is_arch_based() {
    for word in $(os_release_value ID) $(os_release_value ID_LIKE); do
        [ "$word" = "arch" ] && return 0
    done
    has pacman && has makepkg
}

linux_refresh_menus() {
    if has update-desktop-database; then
        update-desktop-database -q "$DATA_DIR/applications" 2>/dev/null || true
    fi
    if has gtk-update-icon-cache && [ -f "$DATA_DIR/icons/hicolor/index.theme" ]; then
        gtk-update-icon-cache -q -t "$DATA_DIR/icons/hicolor" 2>/dev/null || true
    fi
}

# --------------------------------------------------------------------------------------
# GNU/Linux: Arch Linux and derivatives (local pacman package)
# --------------------------------------------------------------------------------------

arch_installed_version() {
    pacman -Q "$PACKAGE" 2>/dev/null | awk '{ print $2 }'
}

# arch_prepare_pkgbuild VERSION DIR: packaging/arch/PKGBUILD and its files at the
# release's tag, with pkgver and the checksums filled in.
arch_prepare_pkgbuild() {
    mkdir -p "$2"
    download_repo_file "$1" packaging/arch/PKGBUILD "$2/PKGBUILD" ||
        die "Could not download packaging/arch/PKGBUILD."
    for file in vhsify-session vhsify.desktop icons/vhsify.svg; do
        download_repo_file "$1" "packaging/$file" "$2/${file##*/}" ||
            die "Could not download packaging/$file."
    done
    release_checksum VHSify-linux.tar.gz
    sed -e "s/^pkgver=.*/pkgver=$1/" \
        -e "s/@ARCHIVE_SHA256@/$CHECKSUM/" \
        -e "s/@SESSION_SHA256@/$(sha256_of "$2/vhsify-session")/" \
        -e "s/@DESKTOP_SHA256@/$(sha256_of "$2/vhsify.desktop")/" \
        -e "s/@ICON_SHA256@/$(sha256_of "$2/vhsify.svg")/" \
        "$2/PKGBUILD" >"$2/PKGBUILD.filled"
    mv "$2/PKGBUILD.filled" "$2/PKGBUILD"
}

arch_install() {
    if [ "$(id -u)" -eq 0 ]; then
        die "Run this as your normal user, not root: it uses sudo when it needs to."
    fi
    version=$(latest_version) || true
    [ -n "$version" ] || die "Could not find the latest VHSify release."

    if [ "$(arch_installed_version)" = "$version-1" ]; then
        say "$PACKAGE $version-1 is up to date."
    else
        if ! has makepkg || ! has fakeroot; then
            say "Installing base-devel (makepkg needs it)"
            # shellcheck disable=SC2046  # an empty flag must vanish
            run_interactive sudo pacman -S --needed $(confirm_flag) base-devel
        fi
        say "Building the $PACKAGE $version package with makepkg"
        arch_prepare_pkgbuild "$version" "$WORKDIR/$PACKAGE"
        # makepkg downloads the release archive, checks it, installs FFmpeg and SoX
        # with pacman and then the package itself.
        # shellcheck disable=SC2046
        (cd "$WORKDIR/$PACKAGE" && run_interactive makepkg -si --needed $(confirm_flag))
    fi

    pacman -Q "$PACKAGE" >/dev/null 2>&1 || die "$PACKAGE did not get installed."
    say "Installed $(pacman -Q "$PACKAGE"), with FFmpeg, SoX and an application menu entry."
    say "Run vhsify, or open VHSify from your application menu."
    say "To uninstall: sudo pacman -R $PACKAGE"
}

# --------------------------------------------------------------------------------------
# GNU/Linux: other distributions (the release's script in your home folder)
# --------------------------------------------------------------------------------------

# Quote a path for the Exec key of a .desktop file.
linux_desktop_quote() {
    printf '"%s"' "$(printf '%s' "$1" | sed 's/[\\"`$]/\\&/g')"
}

# The same menu entry and icon as the Arch package, pointing at the launcher in your
# home folder.
linux_create_menu_entry() {
    version=$1
    mkdir -p "$DATA_DIR/applications" "$DATA_DIR/icons/hicolor/scalable/apps"
    if ! download_repo_file "$version" packaging/icons/vhsify.svg \
        "$DATA_DIR/icons/hicolor/scalable/apps/vhsify.svg"; then
        warn "Could not download VHSify's icon; the menu entry will use a generic one."
    fi
    download_repo_file "$version" packaging/vhsify.desktop "$WORKDIR/vhsify.desktop" ||
        die "Could not download the menu entry (packaging/vhsify.desktop)."
    exec_line="Exec=$(linux_desktop_quote "$SHARE_DIR/vhsify-session") %F"
    sed -e "s|^Exec=.*|$(printf '%s' "$exec_line" | sed 's/[|&\\]/\\&/g')|" \
        -e "/^Exec=/i\\
TryExec=$BIN_DIR/vhsify" \
        "$WORKDIR/vhsify.desktop" >"$DATA_DIR/applications/vhsify.desktop"
    linux_refresh_menus
    say "Added VHSify to your application menu."
}

linux_check_tools() {
    missing=$(missing_tools)
    [ -n "$missing" ] || return 0
    family=" $(os_release_value ID) $(os_release_value ID_LIKE) "
    case "$family" in
        *" debian "* | *" ubuntu "*) command="sudo apt install ffmpeg sox" ;;
        *" fedora "*) command="sudo dnf install ffmpeg sox (FFmpeg comes from RPM Fusion)" ;;
        *" suse "* | *" opensuse "*) command="sudo zypper install ffmpeg sox" ;;
        *) command="" ;;
    esac
    warn "VHSify needs FFmpeg and SoX, and these are missing: $missing"
    if [ -n "$command" ]; then
        warn "Install them with: $command"
    else
        warn "Install FFmpeg and SoX with your distribution's package manager."
    fi
}

linux_install_other() {
    download_release VHSify-linux.tar.gz
    version=$(script_version "$WORKDIR/VHSify-linux/vhsify.sh")
    [ -n "$version" ] || die "VHSify-linux.tar.gz has no vhsify.sh with a version."
    install_script "$WORKDIR/VHSify-linux" "$version"
    linux_create_menu_entry "$version"
    linux_check_tools
    check_path
    say "Installed VHSify $version."
    say "Run vhsify, or open VHSify from your application menu."
    say "To uninstall: rm -rf \"$BIN_DIR/vhsify\" \"$SHARE_DIR\"" \
        "\"$DATA_DIR/applications/vhsify.desktop\"" \
        "\"$DATA_DIR/icons/hicolor/scalable/apps/vhsify.svg\""
}

# --------------------------------------------------------------------------------------
# macOS (Intel or Apple Silicon: the same script runs on both)
# --------------------------------------------------------------------------------------

# macos_create_icon VERSION ICNS: the 1024-pixel icon in packaging/icons at every size
# macOS uses, made with sips and packed with iconutil (both part of macOS).
macos_create_icon() {
    png="$WORKDIR/vhsify.png"
    iconset="$WORKDIR/vhsify.iconset"
    download_repo_file "$1" packaging/icons/vhsify.png "$png" || return 1
    mkdir -p "$iconset"
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$png" --out "$iconset/icon_${size}x${size}.png" >/dev/null ||
            return 1
        sips -z $((size * 2)) $((size * 2)) "$png" \
            --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null || return 1
    done
    iconutil -c icns -o "$2" "$iconset"
}

# macos_create_app VERSION: an app for Launchpad, Spotlight and Finder that opens
# Terminal with the launcher, which asks for a video and runs vhsify.
macos_create_app() {
    say "Installing $MACOS_APP"
    rm -rf "$MACOS_APP"
    mkdir -p "$MACOS_APP/Contents/MacOS" "$MACOS_APP/Contents/Resources"
    if ! macos_create_icon "$1" "$MACOS_APP/Contents/Resources/vhsify.icns"; then
        warn "Could not create VHSify's icon; the app will use a generic one."
    fi

    cat >"$MACOS_APP/Contents/MacOS/VHSify" <<EOF
#!/bin/sh
# Open Terminal with the launcher that install.sh put in $SHARE_DIR.
exec open -a Terminal "$SHARE_DIR/vhsify-session"
EOF
    chmod 755 "$MACOS_APP/Contents/MacOS/VHSify"

    cat >"$MACOS_APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>VHSify</string>
    <key>CFBundleDisplayName</key>
    <string>VHSify</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.evilchuck666.vhsify</string>
    <key>CFBundleExecutable</key>
    <string>VHSify</string>
    <key>CFBundleIconFile</key>
    <string>vhsify</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$1</string>
    <key>CFBundleVersion</key>
    <string>$1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.video</string>
</dict>
</plist>
EOF

    # Downloaded with curl, it carries no quarantine flag; clear any just in case.
    xattr -cr "$MACOS_APP" 2>/dev/null || true
    lsregister="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
    if [ -x "$lsregister" ]; then
        "$lsregister" -f "$MACOS_APP" 2>/dev/null || true
    fi
}

# FFmpeg and SoX may live in Homebrew's or MacPorts' folders, which a non-login
# shell's PATH can lack; the launcher adds them.
macos_check_tools() {
    missing=$(PATH="$PATH:/opt/homebrew/bin:/usr/local/bin:/opt/local/bin" && missing_tools)
    [ -n "$missing" ] || return 0
    warn "VHSify needs FFmpeg and SoX, and these are missing: $missing"
    warn "Install them with Homebrew (https://brew.sh): brew install ffmpeg sox"
}

macos_install() {
    download_release VHSify-macos.tar.gz
    version=$(script_version "$WORKDIR/VHSify-macos/vhsify.sh")
    [ -n "$version" ] || die "VHSify-macos.tar.gz has no vhsify.sh with a version."
    install_script "$WORKDIR/VHSify-macos" "$version"
    macos_create_app "$version"
    macos_check_tools
    check_path
    say "Installed VHSify $version."
    say "Run vhsify, or open VHSify from Launchpad, Spotlight or $MACOS_APP"
    say "To uninstall: rm -rf \"$BIN_DIR/vhsify\" \"$SHARE_DIR\" \"$MACOS_APP\""
}

# --------------------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------------------

main() {
    make_workdir
    case "$(uname -s)" in
        Linux)
            if linux_is_arch_based; then
                arch_install
            else
                linux_install_other
            fi
            ;;
        Darwin)
            macos_install
            ;;
        *)
            die "This script supports GNU/Linux and macOS. On Windows, run in PowerShell:" \
                "irm https://evilchuck666.github.io/VHSify/install.ps1 | iex"
            ;;
    esac
}

main "$@"
