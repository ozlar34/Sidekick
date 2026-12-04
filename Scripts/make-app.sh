#!/bin/zsh
# Build Sidekick (release) and assemble an ad-hoc signed .app bundle at the given path.
# Uses Swift Package Manager (no Xcode project needed).
#
#   Scripts/make-app.sh <path/to/Sidekick.app> [--universal] [--version <x.y.z>]
#
# --universal builds for Apple Silicon and Intel; without it the build is for this Mac only.
# Called by build-and-run.sh (local install) and Scripts/package.sh (release zip).

set -e

APP_DIR="$1"
if [ -z "$APP_DIR" ]; then
    echo "usage: Scripts/make-app.sh <path/to/Sidekick.app> [--universal] [--version <x.y.z>]"
    exit 1
fi
shift

ARCH_FLAGS=()
VERSION="1.0"
while [ $# -gt 0 ]; do
    case "$1" in
        --universal) ARCH_FLAGS=(--arch arm64 --arch x86_64) ;;
        --version) VERSION="$2"; shift ;;
        *) echo "unknown option: $1"; exit 1 ;;
    esac
    shift
done

cd "$(dirname "$0")/.."

echo "Building Sidekick..."
swift build -c release $ARCH_FLAGS 2>&1

BIN_DIR="$(swift build -c release $ARCH_FLAGS --show-bin-path)"
BINARY="$BIN_DIR/Sidekick"

if [ ! -f "$BINARY" ]; then
    echo "Build failed — binary not found at $BINARY"
    exit 1
fi

echo "Build complete."

# Create minimal .app bundle so macOS treats it as an app
MACOS_DIR="$APP_DIR/Contents/MacOS"
RESOURCES_DIR="$APP_DIR/Contents/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"
mkdir -p "$RESOURCES_DIR"

# Copy binary
cp "$BINARY" "$MACOS_DIR/Sidekick"

# Copy app icon
cp "Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"

# Copy SPM-generated resource bundles (e.g. KeyboardShortcuts localizations).
# Without these, Bundle.module traps when dependencies with resources init.
cp -R "$BIN_DIR"/*.bundle "$RESOURCES_DIR/" 2>/dev/null || true

# Write Info.plist (LSUIElement hides from Dock)
cat > "$APP_DIR/Contents/Info.plist" << PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>com.oguzoral.Sidekick</string>
    <key>CFBundleName</key>
    <string>Sidekick</string>
    <key>CFBundleDisplayName</key>
    <string>Sidekick</string>
    <key>CFBundleExecutable</key>
    <string>Sidekick</string>
    <key>CFBundleVersion</key>
    <string>$VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
PLIST

# Ad-hoc code sign
codesign --deep --force --sign - "$APP_DIR" 2>/dev/null && echo "Code signed (ad-hoc)." || echo "Code signing skipped."
