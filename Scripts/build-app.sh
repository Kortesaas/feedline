#!/bin/zsh
# Builds build/Feedline.app, or the path given, with everything it needs inside.
set -euo pipefail
cd "${0:A:h}/.."

swift build -c release --product Feedline
app=${1:-build/Feedline.app}
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/Feedline" "$app/Contents/MacOS/"
# Debug symbols contain the folders of the Mac that built the app.
strip -S "$app/Contents/MacOS/Feedline"
cp Resources/Info.plist "$app/Contents/"
[[ -f Resources/Feedline.icns ]] || swift Scripts/make-icon.swift Resources/Feedline.icns
cp Resources/Feedline.icns "$app/Contents/Resources/"
cp LICENSE THIRD-PARTY.md "$app/Contents/Resources/"
licenses=$app/Contents/Resources/Licenses
mkdir "$licenses"
cp Sources/CSyphon/LICENSE.txt "$licenses/Syphon.txt"

# Copies Homebrew libraries into the app and points the binaries at the copies.
bundle() {
  local binary=$1 library name
  for library in ${(f)"$(otool -L "$binary" | awk 'NR > 1 && $1 ~ /^\/(opt\/homebrew|usr\/local)\// { print $1 }')"}; do
    [[ -n $library ]] || continue
    name=${library:t}
    if [[ ! -f $app/Contents/Frameworks/$name ]]; then
      cp -L "$library" "$app/Contents/Frameworks/$name"
      cp "${library:h:h}"/(COPYING|LICENSE|LICENSE.txt)(N[1]) "$licenses/${name%%.*}.txt"
      chmod u+w "$app/Contents/Frameworks/$name"
      install_name_tool -id "@rpath/$name" "$app/Contents/Frameworks/$name" 2>/dev/null
      bundle "$app/Contents/Frameworks/$name"
    fi
    install_name_tool -change "$library" "@rpath/$name" "$binary" 2>/dev/null
  done
}
bundle "$app/Contents/MacOS/Feedline"
install_name_tool -add_rpath @executable_path/../Frameworks "$app/Contents/MacOS/Feedline" 2>/dev/null

# A certificate, even a self-made one, lets macOS keep the app's permissions from build to build.
own=$(security find-identity -p codesigning | awk '/"Feedline Development"/ { print $2; exit }')
identity=${FEEDLINE_SIGN_IDENTITY:-${own:--}}
for library in "$app"/Contents/Frameworks/*.dylib(N); do codesign --force --sign "$identity" "$library"; done
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict "$app"
echo "$app"
