#!/bin/zsh
# Build a universal Sidekick.app and zip it for a GitHub Release.
#
#   Scripts/package.sh <version>        e.g. Scripts/package.sh 1.5.0
#
# Output: dist/Sidekick-<version>.zip (dist/ is gitignored).
# Publish: gh release create v<version> dist/Sidekick-<version>.zip

set -e

VERSION="$1"
if [ -z "$VERSION" ]; then
    echo "usage: Scripts/package.sh <version>"
    exit 1
fi

cd "$(dirname "$0")/.."

APP="dist/Sidekick.app"
ZIP="dist/Sidekick-$VERSION.zip"

Scripts/make-app.sh "$APP" --universal --version "$VERSION"
codesign --verify --deep --strict "$APP"
for arch in arm64 x86_64; do
    lipo "$APP/Contents/MacOS/Sidekick" -verify_arch "$arch"
done

# ditto keeps the code signature intact inside the zip.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
rm -rf "$APP"

echo "Packaged: $ZIP"
