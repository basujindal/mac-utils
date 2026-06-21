#!/bin/bash
# SlowQuitApps build script
# Builds a signed macOS .app bundle

set -e

# Configuration
APP_NAME="SlowQuitApps"
BUNDLE_ID="com.slowquitapps.app"
VERSION="1.0.0"
BUILD_DIR=".build/release"
APP_DIR="build/${APP_NAME}.app"
DMG_NAME="${APP_NAME}-${VERSION}.dmg"

# Color output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

echo -e "${GREEN}Building ${APP_NAME}...${NC}"

# 1. Clean previous build
echo -e "${YELLOW}Cleaning old build artifacts...${NC}"
rm -rf build/
mkdir -p build/

# 2. Release mode build
echo -e "${YELLOW}Compiling Release version...${NC}"
swift build -c release

# 3. Create .app directory structure
echo -e "${YELLOW}Creating app bundle structure...${NC}"
mkdir -p "${APP_DIR}/Contents/MacOS"
mkdir -p "${APP_DIR}/Contents/Resources"

# 4. Copy executable
cp "${BUILD_DIR}/${APP_NAME}" "${APP_DIR}/Contents/MacOS/"

# 5. Create Info.plist (critical: properly configure GUI app)
cat > "${APP_DIR}/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>${APP_NAME}</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>${BUNDLE_ID}</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>${APP_NAME}</string>
    <key>CFBundleDisplayName</key>
    <string>Slow Quit Apps</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Slow Quit Apps needs to control other applications to enable the delayed quit feature.</string>
</dict>
</plist>
EOF

# 6. Create PkgInfo
echo -n "APPL????" > "${APP_DIR}/Contents/PkgInfo"

# 7. Copy icon if it exists
if [ -f "BuildAssets/AppIcon.icns" ]; then
    cp "BuildAssets/AppIcon.icns" "${APP_DIR}/Contents/Resources/"
    echo -e "${GREEN}Copied app icon${NC}"
fi

# 8. Ad-hoc signing (for local development)
echo -e "${YELLOW}Performing ad-hoc signing...${NC}"
codesign --force --deep --sign - "${APP_DIR}"

# 9. Verify signature
echo -e "${YELLOW}Verifying signature...${NC}"
codesign --verify --verbose=2 "${APP_DIR}" 2>&1 || true

# 10. Create DMG installer (optional)
if command -v create-dmg &> /dev/null || command -v hdiutil &> /dev/null; then
    echo -e "${YELLOW}Creating DMG installer...${NC}"

    # Create temp directory
    DMG_TEMP="build/dmg_temp"
    mkdir -p "${DMG_TEMP}"
    cp -R "${APP_DIR}" "${DMG_TEMP}/"

    # Create symlink to Applications
    ln -s /Applications "${DMG_TEMP}/Applications"

    # Use hdiutil to create DMG
    hdiutil create -volname "${APP_NAME}" \
        -srcfolder "${DMG_TEMP}" \
        -ov -format UDZO \
        "build/${DMG_NAME}"

    # Clean up temp directory
    rm -rf "${DMG_TEMP}"

    echo -e "${GREEN}DMG created: build/${DMG_NAME}${NC}"
fi

# 11. Get final file size
SIZE=$(du -sh "${APP_DIR}" | cut -f1)

echo ""
echo -e "${GREEN}Build complete!${NC}"
echo -e "   App location: ${APP_DIR}"
echo -e "   App size: ${SIZE}"
if [ -f "build/${DMG_NAME}" ]; then
    DMG_SIZE=$(du -sh "build/${DMG_NAME}" | cut -f1)
    echo -e "   DMG location: build/${DMG_NAME}"
    echo -e "   DMG size: ${DMG_SIZE}"
fi
echo ""
echo -e "${YELLOW}Usage:${NC}"
echo "   - Double-click ${APP_DIR} or install from DMG"
echo "   - First run requires granting Accessibility permission"
echo "   - App will show icon in menu bar"
echo ""

# Open build directory
open build/
