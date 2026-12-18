#!/bin/zsh
# Build a scratch .app bundle around the DEBUG build (.build/debug/Sidekick; the harness is not in release builds) and launch it via
# LaunchServices with the debug harness flags. Usage: debug-launch.sh <notes-folder> [port] [headless]
# "headless": the app opens in the background with --debug-headless (never activates; its windows sit behind the
# desktop), so the person at the Mac keeps their keyboard and screen.
set -e
REPO="$(cd "$(dirname "$0")/../.." && pwd)"
S=${TMPDIR:-/tmp}/sidekick-debug; mkdir -p "$S"
NOTES=$(cd "$1" && pwd); PORT=${2:-4567}; MODE=${3:-}
# A notes folder inside the repo (the tracked fixtures) is copied to a fresh scratch folder first: the app can rewrite the
# folder it runs on (saves, and the one-time migration after a prefs reset renames every file), so it never runs on tracked files.
case "$NOTES" in "$REPO"/*)
  COPY=$S/notes; rm -rf "$COPY"; mkdir -p "$COPY"; cp -R "$NOTES"/. "$COPY"/
  echo "debug-launch: running on a copy of $NOTES at $COPY"; NOTES=$COPY ;;
esac
APP=$S/SidekickDebug.app
rm -rf "$APP"; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$REPO/.build/debug/Sidekick" "$APP/Contents/MacOS/Sidekick"
cp -R "$REPO"/.build/debug/*.bundle "$APP/Contents/Resources/" 2>/dev/null || true
cp "$REPO/Resources/"{DashSearch.png,AppIcon.icns,StatusBarIconTemplate.png,StatusBarIconTemplate@2x.png} "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.oguzoral.SidekickDebug</string>
<key>CFBundleName</key><string>SidekickDebug</string>
<key>CFBundleExecutable</key><string>Sidekick</string>
<key>CFBundleVersion</key><string>1.0</string>
<key>CFBundleShortVersionString</key><string>1.0</string>
<key>LSUIElement</key><true/>
<key>NSPrincipalClass</key><string>NSApplication</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>UTExportedTypeDeclarations</key><array><dict>
  <key>UTTypeIdentifier</key><string>com.oguzoral.sidekick.sidebar-row</string>
  <key>UTTypeDescription</key><string>Sidekick sidebar row</string>
  <key>UTTypeConformsTo</key><array><string>public.data</string></array>
</dict></array>
</dict></plist>
PLIST
codesign --deep --force --sign - "$APP" 2>/dev/null || true
# Stop only an earlier debug copy (matched by the scratch bundle's path), never the installed Sidekick.
pkill -f "/sidekick-debug/SidekickDebug.app/Contents/MacOS/Sidekick" 2>/dev/null || true; sleep 1
if [[ "$MODE" == headless ]]; then
  open -g -n "$APP" --args --debug-headless --debug-port "$PORT" --debug-notes-folder "$NOTES"   # -g: not brought forward; notes folder last (doctor reads it from the end)
else
  open -n "$APP" --args --debug-port "$PORT" --debug-notes-folder "$NOTES"
fi
