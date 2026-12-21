#!/bin/sh
# Install WinJitsu on GNU/Linux with one command:
#
#   curl -fsSL https://evilchuck666.github.io/WinJitsu/install.sh | sh
#   wget -qO- https://evilchuck666.github.io/WinJitsu/install.sh | sh
#
# What it installs:
#   Arch Linux and derivatives  the winjitsu AUR package, with an AUR helper (paru, yay,
#                               pikaur, trizen) or with makepkg; it brings xdotool,
#                               python-xlib, the menu entry and the icon
#   Other distributions         the WinJitsu package from PyPI with uv, plus the menu
#                               entry and the icon in your home folder
#
# On both, it adds WinJitsu to your session's autostart, so its daemon starts when
# you log in, and starts the daemon now (or restarts it after an update) when this
# runs in an X11 session. WinJitsu moves windows with xdotool, so there is nothing to
# install on macOS or Windows. Run it again to update.

set -eu

REPO="Evilchuck666/WinJitsu"
RELEASES="https://github.com/$REPO/releases"
RAW="https://raw.githubusercontent.com/$REPO"
AUR_PACKAGE="winjitsu"
AUR_REPOSITORY="https://aur.archlinux.org/$AUR_PACKAGE.git"
PYPI_PACKAGE="WinJitsu"
TOOL_NAME="winjitsu" # uv names the tool after PYPI_PACKAGE, normalized
UV_INSTALLER="https://astral.sh/uv/install.sh"
DATA_HOME="${XDG_DATA_HOME:-$HOME/.local/share}"
AUTOSTART="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/winjitsu.desktop"
MENU_ENTRY="$DATA_HOME/applications/winjitsu.desktop"
ICON="$DATA_HOME/icons/hicolor/scalable/apps/winjitsu.svg"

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
    WORKDIR=$(mktemp -d 2>/dev/null || mktemp -d -t winjitsu)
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

linux_is_arch_based() {
    for word in $(os_release_value ID) $(os_release_value ID_LIKE); do
        [ "$word" = "arch" ] && return 0
    done
    has pacman && has makepkg
}

# Quote a path for the Exec key of a .desktop file.
desktop_quote() {
    printf '"%s"' "$(printf '%s' "$1" | sed 's/[\\"`$]/\\&/g')"
}

# write_entry VERSION EXECUTABLE DEST: data/winjitsu.desktop from the release's tag,
# starting the daemon with EXECUTABLE (a full path, since the menu's or the session's
# PATH may lack uv's bin folder).
write_entry() {
    download_repo_file "$1" data/winjitsu.desktop "$WORKDIR/winjitsu.desktop" ||
        die "Could not download the menu entry (data/winjitsu.desktop)."
    exec_line="Exec=$(desktop_quote "$2") --daemon"
    mkdir -p "$(dirname "$3")"
    sed -e "s|^Exec=.*|$(printf '%s' "$exec_line" | sed 's/[|&\\]/\\&/g')|" \
        -e "/^Exec=/i\\
TryExec=$2" \
        "$WORKDIR/winjitsu.desktop" >"$3"
}

# create_menu_entry VERSION EXECUTABLE: the menu entry and icon in your home folder.
create_menu_entry() {
    write_entry "$1" "$2" "$MENU_ENTRY"
    mkdir -p "$(dirname "$ICON")"
    if ! download_repo_file "$1" data/winjitsu.svg "$ICON"; then
        warn "Could not download WinJitsu's icon; the menu entry will use a generic one."
    fi
    if has update-desktop-database; then
        update-desktop-database -q "$DATA_HOME/applications" 2>/dev/null || true
    fi
    if has gtk-update-icon-cache && [ -f "$DATA_HOME/icons/hicolor/index.theme" ]; then
        gtk-update-icon-cache -q -t "$DATA_HOME/icons/hicolor" 2>/dev/null || true
    fi
    say "Added WinJitsu to your application menu."
}

# --------------------------------------------------------------------------------------
# GNU/Linux: Arch Linux and derivatives (AUR package)
# --------------------------------------------------------------------------------------

arch_find_aur_helper() {
    for helper in paru yay pikaur trizen; do
        if has "$helper"; then
            printf '%s' "$helper"
            return 0
        fi
    done
    return 1
}

arch_install_with_helper() {
    say "Installing $AUR_PACKAGE from the AUR with $1"
    # shellcheck disable=SC2046  # an empty flag must vanish
    run_interactive "$1" -S --needed $(confirm_flag) "$AUR_PACKAGE"
}

# arch_aur_version DIR: pkgver-pkgrel of the AUR package cloned in DIR.
arch_aur_version() {
    pkgver=$(sed -n 's/^[[:space:]]*pkgver = //p' "$1/.SRCINFO" | head -n 1)
    pkgrel=$(sed -n 's/^[[:space:]]*pkgrel = //p' "$1/.SRCINFO" | head -n 1)
    printf '%s-%s' "$pkgver" "$pkgrel"
}

arch_installed_version() {
    pacman -Q "$AUR_PACKAGE" 2>/dev/null | awk '{ print $2 }'
}

arch_install_with_makepkg() {
    say "No AUR helper found: building $AUR_PACKAGE with makepkg"
    if ! has makepkg || ! has fakeroot || ! has git; then
        say "Installing base-devel and git (makepkg and the AUR need them)"
        # shellcheck disable=SC2046
        run_interactive sudo pacman -S --needed $(confirm_flag) base-devel git
    fi
    git clone --quiet --depth 1 "$AUR_REPOSITORY" "$WORKDIR/$AUR_PACKAGE"
    if [ "$(arch_aur_version "$WORKDIR/$AUR_PACKAGE")" = "$(arch_installed_version)" ]; then
        say "$AUR_PACKAGE $(arch_installed_version) is up to date."
        return 0
    fi
    # makepkg installs the dependencies with pacman, builds the wheel and installs the
    # package.
    # shellcheck disable=SC2046
    (cd "$WORKDIR/$AUR_PACKAGE" && run_interactive makepkg -si --needed $(confirm_flag))
}

arch_install() {
    if [ "$(id -u)" -eq 0 ]; then
        die "Run this as your normal user, not root: it uses sudo when it needs to."
    fi
    if helper=$(arch_find_aur_helper); then
        arch_install_with_helper "$helper"
    else
        arch_install_with_makepkg
    fi
    pacman -Q "$AUR_PACKAGE" >/dev/null 2>&1 || die "$AUR_PACKAGE did not get installed."
    say "Installed $(pacman -Q "$AUR_PACKAGE")."

    executable=$(command -v winjitsu) || executable="/usr/bin/winjitsu"
    version=$(latest_version || true)
    # Packages before 0.5.4 have no menu entry of their own. Once one does, a copy in
    # your home folder (from an earlier run of this script) would hide it.
    if [ -f /usr/share/applications/winjitsu.desktop ]; then
        rm -f "$MENU_ENTRY" "$ICON"
    else
        create_menu_entry "$version" "$executable"
    fi
    session_setup "$version" "$executable"
    say "To uninstall: sudo pacman -R $AUR_PACKAGE && rm -f \"$AUTOSTART\""
}

# --------------------------------------------------------------------------------------
# GNU/Linux: other distributions (PyPI package with uv)
# --------------------------------------------------------------------------------------

UV=""

linux_ensure_uv() {
    if has uv; then
        UV=$(command -v uv)
    elif [ -x "$HOME/.local/bin/uv" ]; then
        UV="$HOME/.local/bin/uv"
    else
        say "Installing uv (https://docs.astral.sh/uv/) to install WinJitsu"
        download "$UV_INSTALLER" "$WORKDIR/uv-install.sh"
        sh "$WORKDIR/uv-install.sh" --quiet </dev/null
        for candidate in "${XDG_BIN_HOME:-}/uv" "$HOME/.local/bin/uv" "$HOME/.cargo/bin/uv"; do
            if [ -x "$candidate" ]; then
                UV="$candidate"
                break
            fi
        done
        [ -n "$UV" ] || die "uv was installed, but its executable was not found."
    fi
}

# WinJitsu needs Python 3.10 or newer and python-xlib, which comes from PyPI too; uv
# uses the system's Python if it is new enough, or downloads one.
linux_install_from_pypi() {
    say "Installing $PYPI_PACKAGE from PyPI with uv"
    "$UV" tool install --upgrade "$PYPI_PACKAGE"
}

linux_installed_version() {
    "$("$UV" tool dir)/$TOOL_NAME/bin/python" -I -c \
        "from importlib.metadata import version; print(version('$PYPI_PACKAGE'))" 2>/dev/null
}

# xdotool moves the windows; the PyPI package can't install it.
linux_check_xdotool() {
    has xdotool && return 0
    family=" $(os_release_value ID) $(os_release_value ID_LIKE) "
    case "$family" in
        *" debian "* | *" ubuntu "*) command="sudo apt install xdotool" ;;
        *" fedora "*) command="sudo dnf install xdotool" ;;
        *" suse "* | *" opensuse "*) command="sudo zypper install xdotool" ;;
        *) command="" ;;
    esac
    warn "xdotool is missing; WinJitsu needs it to move windows."
    if [ -n "$command" ]; then
        warn "Install it with: $command"
    else
        warn "Install xdotool with your distribution's package manager."
    fi
}

# The command lives in uv's bin folder; say so if PATH lacks it.
linux_check_path() {
    bin_dir=$("$UV" tool dir --bin)
    case ":$PATH:" in
        *":$bin_dir:"*) ;;
        *) warn "$bin_dir is not in your PATH yet, so your hotkeys need the full path" \
            "($bin_dir/winjitsu). Open a new terminal, or run: $UV tool update-shell" ;;
    esac
}

linux_install_other() {
    linux_ensure_uv
    linux_install_from_pypi
    version=$(linux_installed_version) || version=""
    [ -n "$version" ] || die "WinJitsu did not get installed."
    executable="$("$UV" tool dir --bin)/winjitsu"
    [ -x "$executable" ] || die "$executable is missing after the installation."
    say "Installed WinJitsu $version."
    create_menu_entry "$version" "$executable"
    linux_check_xdotool
    linux_check_path
    session_setup "$version" "$executable"
    say "To uninstall: $UV tool uninstall $PYPI_PACKAGE && rm -f" \
        "\"$MENU_ENTRY\" \"$ICON\" \"$AUTOSTART\""
}

# --------------------------------------------------------------------------------------
# GNU/Linux: the session (all distributions)
# --------------------------------------------------------------------------------------

# A copy of the menu entry in the session's autostart folder starts the daemon when you
# log in. An existing one stays as it is, in case you disabled or edited it.
session_add_autostart() {
    if [ -f "$AUTOSTART" ]; then
        say "Kept your autostart entry $AUTOSTART"
        return 0
    fi
    write_entry "$1" "$2" "$AUTOSTART"
    say "WinJitsu's daemon will start when you log in ($AUTOSTART)."
}

# Start the daemon now, or restart it so that an update takes effect, when this runs
# in an X11 session.
session_start_daemon() {
    if [ "${XDG_SESSION_TYPE:-}" = "wayland" ]; then
        warn "This is a Wayland session: WinJitsu moves X11 windows only, so its daemon" \
            "was not started. Log in to an X11 session to use it."
        return 0
    fi
    if [ -z "${DISPLAY:-}" ]; then
        say "No X11 display here: the daemon will start at your next login, or run: winjitsu --daemon"
        return 0
    fi
    if "$1" --reload-daemon >/dev/null 2>&1; then
        say "Restarted WinJitsu's daemon."
    elif "$1" --daemon >/dev/null 2>&1; then
        say "Started WinJitsu's daemon."
    else
        warn "Could not start WinJitsu's daemon; run winjitsu --daemon to see why."
    fi
}

# session_setup VERSION EXECUTABLE
session_setup() {
    session_add_autostart "$1" "$2"
    session_start_daemon "$2"
    say "Now bind the actions to keys in your window manager or desktop settings, such as"
    say "  Super+Up -> winjitsu N    Super+Right -> winjitsu E    Super+F -> winjitsu TF"
    say "The README lists every action: https://github.com/$REPO#-usage"
}

# --------------------------------------------------------------------------------------
# Entry point
# --------------------------------------------------------------------------------------

main() {
    case "$(uname -s)" in
        Linux) ;;
        *) die "WinJitsu works only on GNU/Linux with an X11 session: it moves windows with xdotool." ;;
    esac
    make_workdir
    if linux_is_arch_based; then
        arch_install
    else
        linux_install_other
    fi
}

main "$@"
