#!/bin/zsh
# Build and run Sidekick as a macOS LSUIElement app
# Uses Swift Package Manager (no Xcode project needed)

set -e

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
cd "$SCRIPT_DIR"

APP_DIR="/Applications/Sidekick.app"

# Build, assemble the .app bundle and ad-hoc sign it (shared with Scripts/package.sh).
Scripts/make-app.sh "$APP_DIR"

# NOTE: this script used to silently mirror the build into
# ~/Applications/Sidekick.app whenever that copy existed, on the assumption
# that Launch-at-Login (SMAppService) pointed there. In practice the
# registered login item was found to point at /Applications/Sidekick.app
# (verified via `sfltool dumpbtm`), so that auto-mirror was just quietly
# recreating a second permanent .app copy every dev-loop run — the actual
# cause of recurring "two Sidekick's" confusion (2026-09-04 cleanup). It has
# been removed: build-and-run.sh now only ever touches /Applications/. If
# you want a separate ~/Applications production install kept in sync,
# run Scripts/make-app.sh ~/Applications/Sidekick.app explicitly — don't let
# this script do it as a side effect.
USER_APP_DIR="$HOME/Applications/Sidekick.app"
if [ -d "$USER_APP_DIR" ]; then
    echo "NOTE: $USER_APP_DIR also exists and was NOT touched by this script."
    echo "      Run Scripts/make-app.sh $USER_APP_DIR if you want it refreshed too — having"
    echo "      both /Applications/Sidekick.app and this copy installed"
    echo "      long-term is what caused the duplicate-app confusion before."
fi

# Kill any running instance so `open` actually launches the freshly built
# binary — `open` on its own just foregrounds an existing process, which
# silently masks code changes when the old instance is still running
# (e.g. auto-launched at login via SMAppService).
pkill -x Sidekick 2>/dev/null && echo "Killed running instance." || true
# Give launchd a moment to notice the process exited before we relaunch.
sleep 1

echo "Launching $APP_DIR..."
open "$APP_DIR"
