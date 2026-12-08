#!/bin/bash
# Crea el DMG para descargar desde la web: firmado con Developer ID y con la app notarizada por Apple,
# para que macOS deje abrirla en cualquier Mac sin avisos.
#
# Uso:
#   scripts/release-dmg.sh            # usa el archivo de build.noindex/Drawer.xcarchive (si no existe, archiva)
#   scripts/release-dmg.sh --archive  # archiva antes de nuevo
#   scripts/release-dmg.sh --dmg-only # solo empaqueta la app ya notarizada de build.noindex/notarized
#
# Deja el DMG en docs/descargas/ (lo sirve GitHub Pages) y enlaza la página de descarga a él.

set -euo pipefail
cd "$(dirname "$0")/.."
unset CPATH C_INCLUDE_PATH CPLUS_INCLUDE_PATH OBJC_INCLUDE_PATH LIBRARY_PATH CFLAGS CPPFLAGS LDFLAGS

TEAM_ID="25G3Q8388L"
ARCHIVE="build.noindex/Drawer.xcarchive"
NOTARIZED="build.noindex/notarized"
APP_NAME="Drawer.app"

if [[ "${1:-}" == "--archive" || ! -d "$ARCHIVE" ]]; then
    echo "==> Archivando"
    xcodegen generate --quiet
    rm -rf "$ARCHIVE"
    xcodebuild -project Drawer.xcodeproj -scheme Drawer -configuration Release \
        -destination 'generic/platform=macOS' -archivePath "$ARCHIVE" \
        -derivedDataPath build.noindex -allowProvisioningUpdates archive | grep -E "^\*\* |error:" || true
fi
VERSION=$(/usr/libexec/PlistBuddy -c "Print :ApplicationProperties:CFBundleShortVersionString" "$ARCHIVE/Info.plist")

if [[ "${1:-}" == "--dmg-only" ]]; then
    SKIP_NOTARIZE=1
fi
if [[ -z "${SKIP_NOTARIZE:-}" ]]; then
echo "==> Firmando con Developer ID y enviando a notarizar ($VERSION)"
OPTIONS="$(mktemp -t devid).plist"
cat > "$OPTIONS" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>developer-id</string>
	<key>destination</key><string>upload</string>
	<key>teamID</key><string>$TEAM_ID</string>
	<key>signingStyle</key><string>automatic</string>
</dict>
</plist>
PLIST
xcodebuild -exportArchive -archivePath "$ARCHIVE" -exportPath build.noindex/devid \
    -exportOptionsPlist "$OPTIONS" -allowProvisioningUpdates 2>&1 | grep -E "EXPORT|error" || true

echo "==> Esperando a Apple"
rm -rf "$NOTARIZED"
for _ in $(seq 1 60); do
    if xcodebuild -exportNotarizedApp -archivePath "$ARCHIVE" -exportPath "$NOTARIZED" 2>&1 | grep -q "EXPORT SUCCEEDED"; then
        break
    fi
    sleep 20
done
fi
APP="$NOTARIZED/$APP_NAME"
[[ -d "$APP" ]] || { echo "error: Apple no devolvió la app notarizada" >&2; exit 1; }
spctl -a "$APP" || { echo "error: Gatekeeper no acepta la app" >&2; exit 1; }

echo "==> Creando el DMG"
DMG_NAME="Drawer-$VERSION.dmg"
STAGING="$(mktemp -d)"
cp -R "$APP" "$STAGING/"
ln -s /Applications "$STAGING/Aplicaciones · Applications"
mkdir -p docs/descargas
rm -f "docs/descargas/$DMG_NAME"
hdiutil create -volname "Cajón · Drawer" -srcfolder "$STAGING" -fs HFS+ -format UDZO -ov "docs/descargas/$DMG_NAME" >/dev/null
rm -rf "$STAGING"

# El DMG se firma solo si el certificado Developer ID está en el llavero. Xcode lo suele usar desde la
# nube al exportar y no lo deja en local: no pasa nada, Gatekeeper comprueba la app notarizada de dentro.
IDENTITY=$(security find-identity -v -p codesigning | grep -o '"Developer ID Application: [^"]*"' | head -1 | tr -d '"' || true)
if [[ -n "$IDENTITY" ]]; then
    codesign --sign "$IDENTITY" --timestamp "docs/descargas/$DMG_NAME"
fi

# La página de descarga apunta siempre a la última versión (cuando la haya).
[[ -f docs/index.html ]] && sed -i '' -E "s#descargas/Drawer-[0-9.]+\.dmg#descargas/$DMG_NAME#g; s#(data-version=\")[0-9.]+#\1$VERSION#g" docs/index.html

# Las copias intermedias (la notarizada, la que guarda el archivo de Xcode) no deben quedar
# registradas en el sistema: la única instalación es la de /Applications.
LSREG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
find "$PWD/build.noindex" -name "$APP_NAME" -type d -prune 2>/dev/null | while IFS= read -r copy; do
    "$LSREG" -u "$copy" 2>/dev/null || true
done

echo "==> Listo: docs/descargas/$DMG_NAME ($(du -h "docs/descargas/$DMG_NAME" | cut -f1))"
