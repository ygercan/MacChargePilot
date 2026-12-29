#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "${ROOT_DIR}"

APP_NAME="MacChargePilot"
HELPER_NAME="MacChargePilotHelper"
BUILD_DIR="${ROOT_DIR}/build"
BUNDLE_DIR="${BUILD_DIR}/${APP_NAME}.app"
RESOURCES_DIR="${ROOT_DIR}/Resources"
ICON_PATH="${RESOURCES_DIR}/AppIcon.icns"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "${ROOT_DIR}/Info.plist")"

rm -rf "${BUILD_DIR}"
mkdir -p "${BUNDLE_DIR}/Contents/MacOS" "${BUNDLE_DIR}/Contents/Resources" "${RESOURCES_DIR}"

echo "Building arm64 release binaries (Apple Silicon)..."
swift build -c release --arch arm64
BIN_DIR="$(swift build -c release --arch arm64 --show-bin-path)"

cp "${BIN_DIR}/${APP_NAME}" "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"
chmod +x "${BUNDLE_DIR}/Contents/MacOS/${APP_NAME}"

cp "${BIN_DIR}/${HELPER_NAME}" "${BUNDLE_DIR}/Contents/MacOS/${HELPER_NAME}"
chmod +x "${BUNDLE_DIR}/Contents/MacOS/${HELPER_NAME}"

echo "Generating app icon..."
swift "${ROOT_DIR}/scripts/generate-icon.swift" "${ICON_PATH}"
cp "${ICON_PATH}" "${BUNDLE_DIR}/Contents/Resources/AppIcon.icns"

echo "Validating and bundling localizations..."
plutil -lint "${ROOT_DIR}/Resources/en.lproj/Localizable.strings" "${ROOT_DIR}/Resources/tr.lproj/Localizable.strings"
cp -R "${ROOT_DIR}/Resources/en.lproj" "${BUNDLE_DIR}/Contents/Resources/"
cp -R "${ROOT_DIR}/Resources/tr.lproj" "${BUNDLE_DIR}/Contents/Resources/"

cp "${ROOT_DIR}/scripts/install-helper.sh" "${BUNDLE_DIR}/Contents/Resources/install-helper.sh"
cp "${ROOT_DIR}/scripts/uninstall-helper.sh" "${BUNDLE_DIR}/Contents/Resources/uninstall-helper.sh"
chmod +x "${BUNDLE_DIR}/Contents/Resources/install-helper.sh" "${BUNDLE_DIR}/Contents/Resources/uninstall-helper.sh"

cp "${ROOT_DIR}/Info.plist" "${BUNDLE_DIR}/Contents/Info.plist"
printf 'APPL????' > "${BUNDLE_DIR}/Contents/PkgInfo"

if [[ "${SIGN_IDENTITY}" == "-" ]]; then
    codesign --force --deep --sign - "${BUNDLE_DIR}"
else
    codesign --force --deep --options runtime --timestamp --sign "${SIGN_IDENTITY}" "${BUNDLE_DIR}"
fi

codesign --verify --verbose "${BUNDLE_DIR}"
echo "Built: ${BUNDLE_DIR}"

if [[ "${CREATE_ZIP:-0}" == "1" ]]; then
    ZIP_NAME="${APP_NAME}-v${VERSION}.zip"
    ZIP_PATH="${BUILD_DIR}/${ZIP_NAME}"
    ditto -c -k --keepParent "${BUNDLE_DIR}" "${ZIP_PATH}"
    (cd "${BUILD_DIR}" && shasum -a 256 "${ZIP_NAME}" > "${ZIP_NAME}.sha256")
    echo "Created ZIP: ${ZIP_PATH}"
fi

if [[ "${CREATE_DMG:-0}" == "1" ]]; then
    DMG_NAME="${APP_NAME}-v${VERSION}.dmg"
    DMG_PATH="${BUILD_DIR}/${DMG_NAME}"
    DMG_STAGE="$(mktemp -d)"
    trap 'rm -rf "${DMG_STAGE}"' EXIT

    cp -R "${BUNDLE_DIR}" "${DMG_STAGE}/${APP_NAME}.app"
    ln -s /Applications "${DMG_STAGE}/Applications"

    hdiutil create \
        -volname "${APP_NAME}" \
        -srcfolder "${DMG_STAGE}" \
        -ov \
        -format UDZO \
        "${DMG_PATH}"

    (cd "${BUILD_DIR}" && shasum -a 256 "${DMG_NAME}" > "${DMG_NAME}.sha256")
    echo "Created DMG: ${DMG_PATH}"
fi
