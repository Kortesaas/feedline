#!/bin/zsh
# Builds the app and packs it for a release.
set -euo pipefail
cd "${0:A:h}/.."
Scripts/build-app.sh
version=$(plutil -extract CFBundleShortVersionString raw Resources/Info.plist)
rm -f build/Feedline-*.zip(N)
ditto -c -k --keepParent build/Feedline.app "build/Feedline-$version.zip"
echo "build/Feedline-$version.zip"
