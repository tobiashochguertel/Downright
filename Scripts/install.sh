#!/bin/bash
# Install Downright.app and the `down` CLI.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SCRATCH="${SCRATCH:-.build-main}"
SWIFTPM_APP="$ROOT/$SCRATCH/bundle/Downright.app"
XCODE_APP="$ROOT/.build-xcode/Build/Products/Release/Downright.app"
APP_SOURCE="${APP_SOURCE:-}"
APP_DEST="${APP_DEST:-/Applications/Downright.app}"
# Explicit BIN_DEST wins (tests, automation, custom prefix). Otherwise the
# installer asks interactive runs whether the CLI is for this user or everyone,
# with the current-user ~/.local/bin choice as the default; non-interactive
# runs (including `mise run downright:deploy`) take that same current-user default.
BIN_DEST="${BIN_DEST:-}"
GLOBAL_BIN_DEST="${GLOBAL_BIN_DEST:-/usr/local/bin}"
CLI_SCOPE="${CLI_SCOPE:-}"

if [ -n "$APP_SOURCE" ] && [ ! -d "$APP_SOURCE" ]; then
    echo "error: requested app artifact does not exist: $APP_SOURCE" >&2
    exit 1
fi

if [ -z "$APP_SOURCE" ]; then
    if [ -d "$XCODE_APP/Contents/PlugIns/DownrightQL.appex" ] \
        && { [ ! -d "$SWIFTPM_APP" ] \
            || [ "$XCODE_APP/Contents/Info.plist" -nt "$SWIFTPM_APP/Contents/Info.plist" ]; }; then
        APP_SOURCE="$XCODE_APP"
    else
        APP_SOURCE="$SWIFTPM_APP"
    fi
fi

if [ ! -d "$APP_SOURCE" ]; then
    echo "Downright.app not built yet — running Scripts/bundle-app.sh"
    "$ROOT/Scripts/bundle-app.sh"
    APP_SOURCE="$SWIFTPM_APP"
fi

if [ ! -x "$APP_SOURCE/Contents/MacOS/Downright" ]; then
    echo "error: candidate has no Downright executable: $APP_SOURCE" >&2
    exit 1
fi
"$ROOT/Scripts/verify-bundle.sh" "$APP_SOURCE"

echo "==> Installing to $APP_DEST"
DEST_PARENT="$(dirname "$APP_DEST")"
STAGE_ROOT="$(mktemp -d "$DEST_PARENT/.downright-install.XXXXXX")"
STAGED_APP="$STAGE_ROOT/Downright.app"
# The backup of the outgoing app deliberately lives OUTSIDE the staging tree
# the exit trap deletes. Between "old app moved aside" and "new app in
# place", the backup is the only copy of the user's installed Downright; an
# interruption there used to destroy it along with the staging directory and
# leave /Applications empty.
BACKUP_ROOT="$(mktemp -d "$DEST_PARENT/.downright-previous.XXXXXX")"
BACKUP_APP="$BACKUP_ROOT/Downright.app"
SWAPPED_IN=0

finish() {
    local status=$?
    # Some shell expansion failures enter EXIT with status zero. Installation
    # is successful only after the verified candidate was actually swapped in.
    if [ "$status" -eq 0 ] && [ "$SWAPPED_IN" != "1" ]; then status=1; fi
    trap - EXIT INT TERM
    rm -rf "$STAGE_ROOT"
    if [ "$SWAPPED_IN" != "1" ] && [ -d "$BACKUP_APP" ]; then
        if mv "$BACKUP_APP" "$APP_DEST" 2>/dev/null; then
            rm -rf "$BACKUP_ROOT"
            echo "The previous Downright.app was restored." >&2
        else
            # Never delete the backup when the restore failed: it is the
            # only copy left. Say where it is instead.
            echo "error: install did not finish and the previous app could not be restored." >&2
            echo "       It is preserved at: $BACKUP_APP" >&2
            BACKUP_ROOT=""
        fi
    fi
    if [ -n "$BACKUP_ROOT" ]; then
        rm -rf "$BACKUP_ROOT"
    fi
    exit "$status"
}
trap finish EXIT
trap 'exit 130' INT TERM
cp -R "$APP_SOURCE" "$STAGED_APP"
codesign --verify --deep --strict "$STAGED_APP"

# A running app would be killed silently here, losing unsaved edits; the
# public installer refuses instead, so do the same and let the user close
# the document they have open.
if pgrep -f "^$APP_DEST/Contents/MacOS/Downright$" >/dev/null 2>&1; then
    echo "error: Downright is running; close it and run this installer again." >&2
    exit 1
fi
if [ -d "$APP_DEST" ]; then mv "$APP_DEST" "$BACKUP_APP"; fi
if ! mv "$STAGED_APP" "$APP_DEST"; then
    if [ -d "$BACKUP_APP" ]; then
        mv "$BACKUP_APP" "$APP_DEST" \
            || { echo "error: could not restore the previous app; it is preserved at $BACKUP_APP" >&2; false; }
    fi
    exit 1
fi
SWAPPED_IN=1
rm -rf "$BACKUP_ROOT"

# Choose where the CLI links go. An explicit BIN_DEST already decided; otherwise
# ask when there is a terminal, preselecting the current-user location.
if [ -z "$BIN_DEST" ]; then
    USER_BIN_DEST="$HOME/.local/bin"
    if [ -z "$CLI_SCOPE" ]; then
        if [ -t 0 ]; then
            echo "==> Where should the 'down' command line tool be installed?"
            echo "    1) Only for the current user — $USER_BIN_DEST  [default]"
            echo "    2) For everyone on this host — $GLOBAL_BIN_DEST"
            while true; do
                printf "Choose [1]: "
                if ! IFS= read -r choice; then
                    echo
                    choice=""
                fi
                case "$choice" in
                    ""|1|"user"|"current") CLI_SCOPE="user"; break ;;
                    2|"global"|"everyone") CLI_SCOPE="global"; break ;;
                    *) echo "Please choose 1 or 2." ;;
                esac
            done
        else
            CLI_SCOPE="user"
            echo "==> No terminal: linking the CLI for the current user only"
        fi
    fi
    case "$CLI_SCOPE" in
        global) BIN_DEST="$GLOBAL_BIN_DEST" ;;
        user|current|"") BIN_DEST="$USER_BIN_DEST" ;;
        *)
            echo "error: unknown CLI_SCOPE '$CLI_SCOPE' (expected 'user' or 'global')" >&2
            exit 1
            ;;
    esac
fi

if [ "$CLI_SCOPE" = "global" ]; then
    echo "==> Linking CLI for everyone on this host into $BIN_DEST"
else
    echo "==> Linking CLI into $BIN_DEST"
fi

CLI_USE_SUDO=0
cli_privileged() {
    if [ "$CLI_USE_SUDO" = "1" ]; then
        sudo "$@"
    else
        "$@"
    fi
}

CLI_LINK_FAILED=0
if ! mkdir -p "$BIN_DEST" 2>/dev/null || [ ! -w "$BIN_DEST" ]; then
    if [ "$CLI_SCOPE" = "global" ] && [ -t 0 ] && command -v sudo >/dev/null 2>&1; then
        echo "    $BIN_DEST needs administrator permission."
        if sudo mkdir -p "$BIN_DEST"; then
            CLI_USE_SUDO=1
        else
            echo "    warning: could not create $BIN_DEST — skipping the CLI links" >&2
            CLI_LINK_FAILED=1
        fi
    else
        # Not fatal: the app itself is installed. The destination needs write
        # access; choose the current-user option or set BIN_DEST when global
        # access is not available.
        echo "    warning: could not create $BIN_DEST — skipping the CLI links" >&2
        CLI_LINK_FAILED=1
    fi
fi
if [ "$CLI_LINK_FAILED" = "0" ]; then
    DOWN_TARGET="$APP_DEST/Contents/MacOS/down"
    if [ "$(readlink "$BIN_DEST/down" 2>/dev/null || true)" != "$DOWN_TARGET" ]; then
        cli_privileged ln -sf "$DOWN_TARGET" "$BIN_DEST/down" \
            || echo "    warning: could not update $BIN_DEST/down"
    fi
    # §3.4 calls the terminal launcher `md`; ship both names and let the user keep
    # whichever fits their muscle memory.
    if ! command -v md >/dev/null 2>&1; then
        cli_privileged ln -sf "$DOWN_TARGET" "$BIN_DEST/md" \
            || echo "    warning: could not create $BIN_DEST/md"
    fi
fi

/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
    -f "$APP_DEST" 2>/dev/null || true

if command -v pluginkit >/dev/null 2>&1; then
    if [ -d "$APP_DEST/Contents/PlugIns/DownrightQL.appex" ]; then
        pluginkit -a "$APP_DEST/Contents/PlugIns/DownrightQL.appex" 2>/dev/null || true
        pluginkit -e use -i com.ezzy.downright.quicklook 2>/dev/null || true
    fi
    if [ -d "$APP_DEST/Contents/PlugIns/DownrightThumb.appex" ]; then
        pluginkit -a "$APP_DEST/Contents/PlugIns/DownrightThumb.appex" 2>/dev/null || true
        pluginkit -e use -i com.ezzy.downright.thumbnail 2>/dev/null || true
    fi
fi

if command -v qlmanage >/dev/null 2>&1; then
    qlmanage -r 2>/dev/null || true
    qlmanage -r cache 2>/dev/null || true
fi

echo
echo "Installed."
if [ -x "$BIN_DEST/down" ]; then
    echo "  down PLAN.md            open a file"
fi
if [ -x "$BIN_DEST/md" ]; then
    echo "  md PLAN.md              same thing"
fi
echo
if [ -d "$APP_DEST/Contents/PlugIns/DownrightQL.appex" ] \
    && [ -d "$APP_DEST/Contents/PlugIns/DownrightThumb.appex" ]; then
    echo "Quick Look: Downright preview and thumbnail extensions registered."
else
    echo "Quick Look: extensions are not present in this bundle."
fi
