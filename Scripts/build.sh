#!/bin/zsh
set -eu
PROJECT_DIR="${0:A:h:h}"
cd "$PROJECT_DIR"
swift build -c release --product NZBRelay
BIN_DIR="$(swift build -c release --show-bin-path)"
APP_DIR="$PROJECT_DIR/Build/NZBPort Downloader.app"
mkdir -p "$PROJECT_DIR/Build"
ICON_BUILD_DIR="$(mktemp -d "$PROJECT_DIR/Build/IconAssets.XXXXXX")"
trap 'rm -r "$ICON_BUILD_DIR"' EXIT
ARCHIVER_ARCHIVE="$PROJECT_DIR/Build/7z2606-mac.tar.xz"
ARCHIVER_SHA256="b6f17920b4240940461dac8ef4009891881ac44d2a5ead625ede2ec8472185dd"
if [[ ! -f "$ARCHIVER_ARCHIVE" ]]; then
    curl -fsSL "https://github.com/ip7z/7zip/releases/download/26.06/7z2606-mac.tar.xz" -o "$ICON_BUILD_DIR/7zip.tar.xz"
    printf '%s  %s\n' "$ARCHIVER_SHA256" "$ICON_BUILD_DIR/7zip.tar.xz" | shasum -a 256 -c -
    mv "$ICON_BUILD_DIR/7zip.tar.xz" "$ARCHIVER_ARCHIVE"
fi
printf '%s  %s\n' "$ARCHIVER_SHA256" "$ARCHIVER_ARCHIVE" | shasum -a 256 -c -
tar -xf "$ARCHIVER_ARCHIVE" -C "$ICON_BUILD_DIR" 7zz License.txt
UNRAR_ARCHIVE="$PROJECT_DIR/Build/rarmacos-arm-723.tar.gz"
UNRAR_SHA256="68b393c000758d477fde43c955ff7542f12f76f3f5e87cdda923152fc791bd4d"
if [[ ! -f "$UNRAR_ARCHIVE" ]]; then
    curl -fsSL "https://www.rarlab.com/rar/rarmacos-arm-723.tar.gz" -o "$ICON_BUILD_DIR/unrar.tar.gz"
    printf '%s  %s\n' "$UNRAR_SHA256" "$ICON_BUILD_DIR/unrar.tar.gz" | shasum -a 256 -c -
    mv "$ICON_BUILD_DIR/unrar.tar.gz" "$UNRAR_ARCHIVE"
fi
printf '%s  %s\n' "$UNRAR_SHA256" "$UNRAR_ARCHIVE" | shasum -a 256 -c -
tar -xzf "$UNRAR_ARCHIVE" -C "$ICON_BUILD_DIR" rar/unrar rar/license.txt
mkdir -p "$APP_DIR/Contents/Helpers"
install -m 755 "$ICON_BUILD_DIR/7zz" "$APP_DIR/Contents/Helpers/7zz"
codesign --force --sign - "$APP_DIR/Contents/Helpers/7zz"
install -m 755 "$ICON_BUILD_DIR/rar/unrar" "$APP_DIR/Contents/Helpers/unrar"
codesign --force --sign - "$APP_DIR/Contents/Helpers/unrar"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
cp "$BIN_DIR/NZBRelay" "$APP_DIR/Contents/MacOS/NZBPortDownloader"
xcrun strip -S "$APP_DIR/Contents/MacOS/NZBPortDownloader"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
swift "$PROJECT_DIR/Scripts/RenderBrand.swift" "$PROJECT_DIR/Resources"
install -m 644 "$ICON_BUILD_DIR/License.txt" "$APP_DIR/Contents/Resources/7-Zip-License.txt"
install -m 644 "$ICON_BUILD_DIR/rar/license.txt" "$APP_DIR/Contents/Resources/UnRAR-License.txt"
cp "$PROJECT_DIR/Resources/BrandMark.png" "$APP_DIR/Contents/Resources/BrandMark.png"
RESOURCE_BUNDLE="NZBRelay_RelayCore.bundle"
if [[ -d "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE" ]]; then
    rm -r "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"
fi
cp -R "$BIN_DIR/$RESOURCE_BUNDLE" "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"
xcrun actool "$PROJECT_DIR/Resources/NZBPort.icon" \
    --compile "$ICON_BUILD_DIR" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon NZBPort \
    --output-partial-info-plist "$ICON_BUILD_DIR/IconInfo.plist" \
    --output-format human-readable-text
cp "$ICON_BUILD_DIR/Assets.car" "$ICON_BUILD_DIR/NZBPort.icns" "$APP_DIR/Contents/Resources/"
/usr/libexec/PlistBuddy -c 'Merge '"$ICON_BUILD_DIR/IconInfo.plist" "$APP_DIR/Contents/Info.plist"
codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
plutil -lint "$APP_DIR/Contents/Info.plist"
printf '%s\n' "$APP_DIR"
