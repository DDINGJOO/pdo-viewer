#!/bin/bash
# Builds "PDO Viewer.app" and a zip in dist/. Needs only the Command Line Tools.
# usage: scripts/build-app.sh [version]     ARCHS="arm64" limits the architectures.
set -euo pipefail
cd "$(dirname "$0")/.."
version="${1:-0.1.0}"
app="dist/PDO Viewer.app"
binaries=()
for arch in ${ARCHS:-arm64 x86_64}; do
  swift build -c release --product PDOViewer --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch"
  binaries+=("$(swift build -c release --triple "$arch-apple-macosx13.0" --scratch-path ".build/$arch" --show-bin-path)/PDOViewer")
done
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/PDOViewer"
# Debug records contain the builder's folder names.
strip -S "$app/Contents/MacOS/PDOViewer"
sed "s/VERSION/$version/" App/Info.plist > "$app/Contents/Info.plist"
cp -R App/*.lproj "$app/Contents/Resources/"
if [ -f App/AppIcon.icns ]; then
  cp App/AppIcon.icns "$app/Contents/Resources/"
  plutil -insert CFBundleIconFile -string AppIcon "$app/Contents/Info.plist"
fi
plutil -lint "$app/Contents/Info.plist" "$app"/Contents/Resources/*.lproj/*.strings > /dev/null
codesign --force --sign "${SIGN_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
ditto -c -k --norsrc --noextattr --noacl --keepParent "$app" "dist/PDO-Viewer-$version.zip"
echo "built $app and dist/PDO-Viewer-$version.zip"
