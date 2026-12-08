#!/bin/bash
# Compila la app desde la terminal. Uso: scripts/build.sh [Debug|Release]
# Limpia las variables de MacPorts/Homebrew que rompen la compilación de módulos del sistema.
set -euo pipefail
cd "$(dirname "$0")/.."
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH LIBRARY_PATH CFLAGS CPPFLAGS LDFLAGS
CONFIG="${1:-Debug}"
xcodegen generate --quiet
xcodebuild -project Drawer.xcodeproj -scheme Drawer -configuration "$CONFIG" \
  -derivedDataPath build.noindex -destination 'platform=macOS' build | grep -E "^\/.*: (error|warning):|^\*\* |^error:" || true
# Las compilaciones van a build.noindex/: Spotlight (y con él el Launchpad) no indexa carpetas que
# acaban en .noindex. Además se quitan del registro de apps: la única instalación es /Applications.
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister \
  -u "$PWD/build.noindex/Build/Products/$CONFIG/Drawer.app" 2>/dev/null || true
echo "App: build.noindex/Build/Products/$CONFIG/Drawer.app"
