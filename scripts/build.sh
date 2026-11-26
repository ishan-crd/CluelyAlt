#!/bin/zsh
# Builds Veil.app into ./build and (optionally) installs it to ~/Applications.
#   ./scripts/build.sh            build
#   ./scripts/build.sh --install  build, install and launch
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=build/Veil.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Veil "$APP/Contents/MacOS/Veil"
cp Resources/Info.plist "$APP/Contents/Info.plist"

if [[ ! -f build/AppIcon.icns ]]; then
  swift scripts/make-icon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi
cp build/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Sign with a stable identity if one exists so macOS remembers permissions across rebuilds.
IDENTITY="${VEIL_SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk -F'"' 'NR==1{print $2}')}"
codesign --force --deep --sign "${IDENTITY:--}" "$APP"
echo "Built $APP (signed with: ${IDENTITY:-ad-hoc})"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x Veil 2>/dev/null || true
  mkdir -p ~/Applications
  rm -rf ~/Applications/Veil.app
  cp -R "$APP" ~/Applications/
  open ~/Applications/Veil.app
  echo "Installed to ~/Applications/Veil.app"
fi
