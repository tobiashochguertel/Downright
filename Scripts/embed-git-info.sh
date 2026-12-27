#!/bin/bash
# Embed the source build's Git details into an app bundle's Info.plist.
#
# Usage: Scripts/embed-git-info.sh /path/to/Downright.app/Contents/Info.plist
#
# Writes:
#   DownrightGitCommit  full HEAD commit SHA
#   DownrightGitBranch  current branch (detached when HEAD is not a branch)
#   DownrightGitDate    commit date, ISO 8601
#   DownrightGitDirty   true when the working tree had uncommitted changes
#
# The About window and `down --about` read these keys from the installed app.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PLIST="${1:?usage: embed-git-info.sh /path/to/Info.plist}"
[ -f "$PLIST" ] || { echo "error: plist not found: $PLIST" >&2; exit 1; }
PB=/usr/libexec/PlistBuddy

set_string() {
    "$PB" -c "Delete :$1" "$PLIST" >/dev/null 2>&1 || true
    "$PB" -c "Add :$1 string $2" "$PLIST"
}

# A source archive without Git metadata leaves the bundle untouched; the app
# reports that Git details are unavailable instead of inventing a commit.
if ! COMMIT="$(git -C "$ROOT" rev-parse HEAD 2>/dev/null)"; then
    echo "warning: $ROOT is not a Git checkout; Git details not embedded" >&2
    exit 0
fi
BRANCH="$(git -C "$ROOT" rev-parse --abbrev-ref HEAD 2>/dev/null || true)"
[ -n "$BRANCH" ] || BRANCH="detached"
if [ "$BRANCH" = "HEAD" ]; then BRANCH="detached"; fi
DATE="$(git -C "$ROOT" log -1 --format=%cI HEAD)"
if git -C "$ROOT" diff --quiet --ignore-submodules -- \
    && git -C "$ROOT" diff --cached --quiet --ignore-submodules -- \
    && [ -z "$(git -C "$ROOT" ls-files --others --exclude-standard)" ]; then
    DIRTY=false
else
    DIRTY=true
fi

set_string DownrightGitCommit "$COMMIT"
set_string DownrightGitBranch "$BRANCH"
set_string DownrightGitDate "$DATE"
"$PB" -c "Delete :DownrightGitDirty" "$PLIST" >/dev/null 2>&1 || true
"$PB" -c "Add :DownrightGitDirty bool $DIRTY" "$PLIST"

echo "    Git: $COMMIT ($BRANCH, $DATE, dirty=$DIRTY)"
