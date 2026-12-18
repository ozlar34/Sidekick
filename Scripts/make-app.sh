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

UNIVERSAL=0
VERSION="1.0"
while [ $# -gt 0 ]; do
    case "$1" in
        --universal) UNIVERSAL=1 ;;
        --version) VERSION="$2"; shift ;;
        *) echo "unknown option: $1"; exit 1 ;;
    esac
    shift
done

cd "$(dirname "$0")/.."

SHORT_VERSION="$VERSION"
BUILD_VERSION="$VERSION"
if [[ "$VERSION" == *-rc.* ]]; then
    SHORT_VERSION="${VERSION%%-rc.*}"
    BUILD_VERSION="${SHORT_VERSION}fc${VERSION##*-rc.}"
fi

echo "Building Sidekick..."
if [ "$UNIVERSAL" = 1 ]; then
    # One build per architecture, then lipo. A single multi-arch build (--arch arm64 --arch x86_64)
    # goes through another build system, which fails on the KeyboardShortcuts package.
    # Copy each slice out before the next build: newer toolchains use one output folder for both.
    SLICE_DIR="$(mktemp -d)"
    trap 'rm -rf "$SLICE_DIR"' EXIT
    for TRIPLE in arm64-apple-macosx x86_64-apple-macosx; do
        swift build -c release --triple "$TRIPLE" 2>&1
        BIN_DIR="$(swift build -c release --triple "$TRIPLE" --show-bin-path)"
        cp "$BIN_DIR/Sidekick" "$SLICE_DIR/$TRIPLE"
    done
    BINARY="$SLICE_DIR/Sidekick"
    lipo -create "$SLICE_DIR/arm64-apple-macosx" "$SLICE_DIR/x86_64-apple-macosx" -output "$BINARY"
else
    swift build -c release 2>&1
    BIN_DIR="$(swift build -c release --show-bin-path)"
    BINARY="$BIN_DIR/Sidekick"
fi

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

# Copy the app icon and the menu bar icon (1x and 2x template images).
# Without the template images AppDelegate falls back to an SF Symbol, so a missing one fails the build.
for ICON in DashSearch.png AppIcon.icns StatusBarIconTemplate.png StatusBarIconTemplate@2x.png; do
    if [ ! -f "Resources/$ICON" ]; then
        echo "Missing Resources/$ICON — run swift Scripts/generate-icon.swift, then build again."
        exit 1
    fi
    cp "Resources/$ICON" "$RESOURCES_DIR/$ICON"
done

# Copy SPM-generated resource bundles (e.g. KeyboardShortcuts localizations).
# Without these, Bundle.module traps when dependencies with resources init.
cp -R "$BIN_DIR"/KeyboardShortcuts_KeyboardShortcuts.bundle "$RESOURCES_DIR/"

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
    <string>$BUILD_VERSION</string>
    <key>CFBundleShortVersionString</key>
    <string>$SHORT_VERSION</string>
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
    <key>UTExportedTypeDeclarations</key>
    <array>
        <dict>
            <key>UTTypeIdentifier</key>
            <string>com.oguzoral.sidekick.sidebar-row</string>
            <key>UTTypeDescription</key>
            <string>Sidekick sidebar row</string>
            <key>UTTypeConformsTo</key>
            <array>
                <string>public.data</string>
            </array>
        </dict>
    </array>
</dict>
</plist>
PLIST

# Ad-hoc code sign
codesign --deep --force --sign - "$APP_DIR"
echo "Code signed (ad-hoc)."
