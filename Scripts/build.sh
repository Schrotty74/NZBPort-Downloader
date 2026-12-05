#!/bin/zsh
set -eu
PROJECT_DIR="${0:A:h:h}"
cd "$PROJECT_DIR"
swift build -c release --product NZBPortDownloader
BIN_DIR="$(swift build -c release --show-bin-path)"
DESTINATION="${NZBPORT_BUILD_APP_DIR:-$PROJECT_DIR/Build/NZBPort Downloader.app}"
mkdir -p "$PROJECT_DIR/Build"
ICON_BUILD_DIR="$(mktemp -d "$PROJECT_DIR/Build/IconAssets.XXXXXX")"
trap 'rm -r "$ICON_BUILD_DIR"' EXIT
APP_DIR="$ICON_BUILD_DIR/NZBPort Downloader.app"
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
cp "$BIN_DIR/NZBPortDownloader" "$APP_DIR/Contents/MacOS/NZBPortDownloader"
xcrun strip -S "$APP_DIR/Contents/MacOS/NZBPortDownloader"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
install -m 644 "$ICON_BUILD_DIR/License.txt" "$APP_DIR/Contents/Resources/7-Zip-License.txt"
install -m 644 "$ICON_BUILD_DIR/rar/license.txt" "$APP_DIR/Contents/Resources/UnRAR-License.txt"
swift "$PROJECT_DIR/Scripts/RenderBrand.swift" "$PROJECT_DIR/Resources" "$APP_DIR/Contents/Resources/BrandMark.png"
RESOURCE_BUNDLE="NZBPortDownloader_DownloaderCore.bundle"
cp -R "$BIN_DIR/$RESOURCE_BUNDLE" "$APP_DIR/Contents/Resources/$RESOURCE_BUNDLE"
xcrun actool "$PROJECT_DIR/Resources/NZBPortDownloader.icon" \
    --compile "$ICON_BUILD_DIR" --platform macosx \
    --minimum-deployment-target 26.0 --app-icon NZBPortDownloader \
    --output-partial-info-plist "$ICON_BUILD_DIR/IconInfo.plist" \
    --output-format human-readable-text
cp "$ICON_BUILD_DIR/Assets.car" "$ICON_BUILD_DIR/NZBPortDownloader.icns" "$APP_DIR/Contents/Resources/"
/usr/libexec/PlistBuddy -c 'Merge '"$ICON_BUILD_DIR/IconInfo.plist" "$APP_DIR/Contents/Info.plist"
codesign --force --sign - "$APP_DIR"
codesign --verify --strict "$APP_DIR"
plutil -lint "$APP_DIR/Contents/Info.plist"
mkdir -p "${DESTINATION:h}"
if [[ -e "$DESTINATION" ]]; then
    mv "$DESTINATION" "$ICON_BUILD_DIR/Previous.app"
fi
if ! mv "$APP_DIR" "$DESTINATION"; then
    if [[ -d "$ICON_BUILD_DIR/Previous.app" ]]; then
        if ! mv "$ICON_BUILD_DIR/Previous.app" "$DESTINATION"; then
            trap - EXIT
            printf 'Previous app retained at %s\n' "$ICON_BUILD_DIR/Previous.app" >&2
        fi
    fi
    exit 1
fi
printf '%s\n' "$DESTINATION"
