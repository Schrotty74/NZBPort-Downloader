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
PAR2_VERSION="1.5.0"
PAR2_ARCHIVE="$PROJECT_DIR/Build/par2cmdline-turbo-$PAR2_VERSION-macos-arm64.zip"
PAR2_LICENSE="$PROJECT_DIR/Build/par2cmdline-turbo-$PAR2_VERSION-COPYING"
PAR2_SHA256="d016436356ef706c50ad5a4ee6316eef8138ab8d8177732ab97b9c2ad95b0990"
PAR2_LICENSE_SHA256="edaef632cbb643e4e7a221717a6c441a4c1a7c918e6e4d56debc3d8739b233f6"
if [[ ! -f "$PAR2_ARCHIVE" ]]; then
    curl -fsSL "https://github.com/animetosho/par2cmdline-turbo/releases/download/v$PAR2_VERSION/par2cmdline-turbo-$PAR2_VERSION-macos-arm64.zip" -o "$ICON_BUILD_DIR/par2.zip"
    printf '%s  %s\n' "$PAR2_SHA256" "$ICON_BUILD_DIR/par2.zip" | shasum -a 256 -c -
    mv "$ICON_BUILD_DIR/par2.zip" "$PAR2_ARCHIVE"
fi
if [[ ! -f "$PAR2_LICENSE" ]]; then
    curl -fsSL "https://raw.githubusercontent.com/animetosho/par2cmdline-turbo/v$PAR2_VERSION/COPYING" -o "$ICON_BUILD_DIR/par2-COPYING"
    printf '%s  %s\n' "$PAR2_LICENSE_SHA256" "$ICON_BUILD_DIR/par2-COPYING" | shasum -a 256 -c -
    mv "$ICON_BUILD_DIR/par2-COPYING" "$PAR2_LICENSE"
fi
printf '%s  %s\n' "$PAR2_SHA256" "$PAR2_ARCHIVE" | shasum -a 256 -c -
printf '%s  %s\n' "$PAR2_LICENSE_SHA256" "$PAR2_LICENSE" | shasum -a 256 -c -
unzip -oq "$PAR2_ARCHIVE" par2 -d "$ICON_BUILD_DIR"
mkdir -p "$APP_DIR/Contents/Helpers"
install -m 755 "$ICON_BUILD_DIR/7zz" "$APP_DIR/Contents/Helpers/7zz"
codesign --force --sign - "$APP_DIR/Contents/Helpers/7zz"
install -m 755 "$ICON_BUILD_DIR/rar/unrar" "$APP_DIR/Contents/Helpers/unrar"
codesign --force --sign - "$APP_DIR/Contents/Helpers/unrar"
install -m 755 "$ICON_BUILD_DIR/par2" "$APP_DIR/Contents/Helpers/par2"
codesign --force --sign - "$APP_DIR/Contents/Helpers/par2"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"
zsh "$PROJECT_DIR/Scripts/build-nntp-direct-search.sh" "$APP_DIR/Contents/Helpers/nntp-direct-search" \
    "$APP_DIR/Contents/Resources/NNTP-Direct-Search-Licenses.txt"
codesign --force --sign - "$APP_DIR/Contents/Helpers/nntp-direct-search"
cp "$BIN_DIR/NZBPortDownloader" "$APP_DIR/Contents/MacOS/NZBPortDownloader"
xcrun strip -S "$APP_DIR/Contents/MacOS/NZBPortDownloader"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
install -m 644 "$ICON_BUILD_DIR/License.txt" "$APP_DIR/Contents/Resources/7-Zip-License.txt"
install -m 644 "$ICON_BUILD_DIR/rar/license.txt" "$APP_DIR/Contents/Resources/UnRAR-License.txt"
install -m 644 "$PAR2_LICENSE" "$APP_DIR/Contents/Resources/PAR2-License.txt"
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
