#!/bin/zsh
# Build the isolated local review app. Inputs are copied into the signed bundle.
set -eu
cd "$(dirname "$0")/.."
samples="${1:?pass the folder of sample notes}"
guide="${2:?pass the walkthrough HTML file}"
target="${3:-$HOME/Applications/Sidekick Preview.app}"
[[ ! -e "$target" ]] || { echo "Destination already exists: $target" >&2; exit 1; }
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
app="$scratch/Sidekick Preview.app"
Scripts/make-app.sh "$app" --version 1.7.0
plist="$app/Contents/Info.plist"
plutil -replace CFBundleIdentifier -string com.oguzoral.SidekickPreview "$plist"
for key in CFBundleName CFBundleDisplayName CFBundleExecutable; do
    plutil -replace "$key" -string "Sidekick Preview" "$plist"
done
mv "$app/Contents/MacOS/Sidekick" "$app/Contents/MacOS/Sidekick Preview"
cp -R "$samples" "$app/Contents/Resources/SampleNotes"
cp "$guide" "$app/Contents/Resources/Walkthrough.html"
codesign --deep --force --sign - "$app"
codesign --verify --deep --strict "$app"
mkdir -p "$(dirname "$target")"
mv "$app" "$target"
echo "Preview ready at $target"
