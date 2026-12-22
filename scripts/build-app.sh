#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Landlord"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
ICONSET_DIR="$BUILD_DIR/AppIcon.iconset"
ICNS_PATH="$BUILD_DIR/AppIcon.icns"

UNIVERSAL=false
PACKAGE=false
VERSION_TAG=""

while [[ $# -gt 0 ]]; do
    case "$1" in
        --universal)
            UNIVERSAL=true
            shift
            ;;
        --package)
            PACKAGE=true
            shift
            ;;
        --version)
            VERSION_TAG="${2:-}"
            shift 2
            ;;
        *)
            echo "Unknown option: $1" >&2
            echo "Usage: $0 [--universal] [--package] [--version v1.0.0]" >&2
            exit 1
            ;;
    esac
done

cd "$ROOT_DIR"

if [[ "$UNIVERSAL" == true ]]; then
    ARCH_LABEL="universal"
    echo "==> [1/5] Building Universal release binary (arm64 + x86_64)..."
    swift build -c release --arch arm64 --arch x86_64
    BIN_PATH="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)/$APP_NAME"
else
    ARCH_LABEL="$(uname -m)"
    echo "==> [1/5] Building native release binary ($ARCH_LABEL)..."
    swift build -c release
    BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
fi

if [[ ! -f "$BIN_PATH" ]]; then
    echo "ERROR: Built binary not found at $BIN_PATH" >&2
    exit 1
fi

echo "==> [2/5] Generating macOS AppIcon.icns..."
rm -rf "$ICONSET_DIR" "$ICNS_PATH"
mkdir -p "$BUILD_DIR"
swift "$ROOT_DIR/scripts/generate-icon.swift" "$ICONSET_DIR"
/usr/bin/iconutil -c icns "$ICONSET_DIR" -o "$ICNS_PATH"
rm -rf "$ICONSET_DIR"

echo "==> [3/5] Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"
cp "$BIN_PATH" "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
chmod +x "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
cp "$ROOT_DIR/Resources/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
cp "$ICNS_PATH" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
rm -f "$ICNS_PATH"

if [[ -n "$VERSION_TAG" ]]; then
    CLEAN_VERSION="${VERSION_TAG#v}"
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $CLEAN_VERSION" "$APP_BUNDLE/Contents/Info.plist"
else
    CLEAN_VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP_BUNDLE/Contents/Info.plist")"
    VERSION_TAG="v${CLEAN_VERSION}"
fi

# An ad-hoc signature changes with every build, so macOS treats each one as a new app and asks for folder access
# again. A self-signed certificate with this name in the login keychain keeps local builds recognizable.
LOCAL_IDENTITY="Landlord Local Signing"
SIGN_IDENTITY="-"
if [[ "$PACKAGE" == false ]] && /usr/bin/security find-identity -p codesigning | grep -qF "\"$LOCAL_IDENTITY\""; then
    SIGN_IDENTITY="$LOCAL_IDENTITY"
fi

echo "==> [4/5] Applying code signature (identity: $SIGN_IDENTITY; no sandbox, no quarantine)..."
/usr/bin/codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_BUNDLE"

echo "==> [5/5] Verifying bundle..."
/usr/bin/codesign --verify --deep --strict "$APP_BUNDLE"
/usr/bin/file "$APP_BUNDLE/Contents/MacOS/$APP_NAME"
ls -lh "$APP_BUNDLE/Contents/MacOS/$APP_NAME"

if [[ "$PACKAGE" == true ]]; then
    DIST_DIR="$BUILD_DIR/dist"
    DMG_STAGE="$BUILD_DIR/dmg-staging"
    ZIP_NAME="${APP_NAME}-${VERSION_TAG}-macos-${ARCH_LABEL}.zip"
    DMG_NAME="${APP_NAME}-${VERSION_TAG}-macos-${ARCH_LABEL}.dmg"

    echo "==> Packaging release artifacts into $DIST_DIR..."
    rm -rf "$DIST_DIR" "$DMG_STAGE"
    mkdir -p "$DIST_DIR" "$DMG_STAGE"

    # 1. ZIP archive preserving macOS app bundle metadata
    /usr/bin/ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$DIST_DIR/$ZIP_NAME"

    # 2. Drag-and-drop DMG with /Applications symlink
    cp -R "$APP_BUNDLE" "$DMG_STAGE/$APP_NAME.app"
    ln -s /Applications "$DMG_STAGE/Applications"
    /usr/bin/hdiutil create \
        -volname "$APP_NAME $VERSION_TAG" \
        -srcfolder "$DMG_STAGE" \
        -ov -format UDZO \
        "$DIST_DIR/$DMG_NAME"
    rm -rf "$DMG_STAGE"

    # 3. SHA256 checksums
    (cd "$DIST_DIR" && /usr/bin/shasum -a 256 "$DMG_NAME" "$ZIP_NAME" > SHA256SUMS.txt)
    echo "Release artifacts ready:"
    ls -lh "$DIST_DIR"
    cat "$DIST_DIR/SHA256SUMS.txt"
fi
