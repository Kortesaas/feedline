#!/bin/zsh
# Builds the app and packs it for a release. A copy in build/ that is running stays as it is.
set -euo pipefail
cd "${0:A:h}/.."
app=build/release/Feedline.app
Scripts/build-app.sh "$app"
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
rm -f build/Feedline-*.zip(N)
ditto -c -k --keepParent "$app" "build/Feedline-$version.zip"
echo "build/Feedline-$version.zip"
