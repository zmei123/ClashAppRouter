#!/usr/bin/env zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

VERSION="0.3.2"
ARCH="$(uname -m)"
APP_PATH="$ROOT_DIR/build/ClashAppRouter.app"
DIST_DIR="$ROOT_DIR/dist"
DMG_STAGING="$ROOT_DIR/build/dmg-staging"
DMG_RW="$ROOT_DIR/build/ClashAppRouter-temp.dmg"
DMG_OUT="$DIST_DIR/ClashAppRouter-${VERSION}-${ARCH}.dmg"
PKG_COMPONENT="$ROOT_DIR/build/ClashAppRouter-component.pkg"
PKG_OUT="$DIST_DIR/ClashAppRouter-${VERSION}-${ARCH}.pkg"

if [[ ! -d "$APP_PATH" ]]; then
  "$ROOT_DIR/scripts/build_app.sh"
fi

rm -rf "$DMG_STAGING" "$DMG_RW" "$PKG_COMPONENT" "$DMG_OUT" "$PKG_OUT"
mkdir -p "$DIST_DIR" "$DMG_STAGING"

# 1. Build DMG (drag-to-Applications installer)
echo "Packaging DMG: $DMG_OUT"
cp -R "$APP_PATH" "$DMG_STAGING/ClashAppRouter.app"
ln -s /Applications "$DMG_STAGING/Applications"
if [[ -f "$ROOT_DIR/build/AppIcon.icns" ]]; then
  cp "$ROOT_DIR/build/AppIcon.icns" "$DMG_STAGING/.VolumeIcon.icns"
fi

hdiutil create \
  -volname "ClashAppRouter" \
  -srcfolder "$DMG_STAGING" \
  -ov \
  -format UDZO \
  -imagekey zlib-level=9 \
  "$DMG_OUT"

# 2. Build PKG (double-click wizard installer -> /Applications)
echo "Packaging PKG: $PKG_OUT"
pkgbuild \
  --component "$APP_PATH" \
  --install-location "/Applications" \
  --identifier "local.clashapprouter.app" \
  --version "$VERSION" \
  "$PKG_COMPONENT"

productbuild \
  --package "$PKG_COMPONENT" \
  "$PKG_OUT"

rm -rf "$DMG_STAGING" "$PKG_COMPONENT"

echo "Installers created:"
ls -lh "$DMG_OUT" "$PKG_OUT"
