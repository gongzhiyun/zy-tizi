#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Tizi"
BUNDLE_ID="com.tizi.client"
HELPER_ID="$BUNDLE_ID.proxy"
HELPER_NAME="TiziProxyHelper"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
CONTENTS="$APP_BUNDLE/Contents"
MACOS_DIR="$CONTENTS/MacOS"
RESOURCES_DIR="$CONTENTS/Resources"

INSTALL_APP=0
FORCE_ADHOC=0
APP_VERSION="${TIZI_VERSION:-}"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --install)
      INSTALL_APP=1
      shift
      ;;
    --adhoc)
      FORCE_ADHOC=1
      shift
      ;;
    --version)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --version requires a value" >&2
        exit 1
      fi
      APP_VERSION="$2"
      shift 2
      ;;
    *)
      echo "Usage: $0 [--install] [--adhoc] [--version X.Y.Z]" >&2
      exit 1
      ;;
  esac
done

if [[ -z "$APP_VERSION" && -f "$ROOT_DIR/VERSION" ]]; then
  APP_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi
APP_VERSION="${APP_VERSION#v}"
APP_VERSION="${APP_VERSION:-1.0.0}"

if [[ -n "${TIZI_BUILD_NUMBER:-}" ]]; then
  BUILD_NUMBER="$TIZI_BUILD_NUMBER"
elif git -C "$ROOT_DIR" rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  && git -C "$ROOT_DIR" rev-parse --verify HEAD >/dev/null 2>&1; then
  BUILD_NUMBER="$(git -C "$ROOT_DIR" rev-list --count HEAD)"
else
  BUILD_NUMBER="1"
fi

echo "==> Building $APP_NAME $APP_VERSION (build $BUILD_NUMBER) release binary..."
cd "$ROOT_DIR"
# Keep the linked SDK distinct from the deployment target for native AppKit styling.
swift build -c release \
  -Xlinker -platform_version -Xlinker macos -Xlinker 14.0 \
  -Xlinker "$(xcrun --sdk macosx --show-sdk-version)"

BIN_PATH="$(swift build -c release --show-bin-path)/$APP_NAME"
if [[ ! -f "$BIN_PATH" ]]; then
  echo "Error: Built binary not found at $BIN_PATH"
  exit 1
fi

echo "==> Assembling standalone $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR/bin" "$RESOURCES_DIR/rules" "$RESOURCES_DIR/Licenses"
cp "$BIN_PATH" "$MACOS_DIR/$APP_NAME"
chmod +x "$MACOS_DIR/$APP_NAME"
RESOURCE_BUNDLE="$(dirname "$BIN_PATH")/Tizi_Tizi.bundle"
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
  echo "Error: Resource bundle missing at $RESOURCE_BUNDLE" >&2
  exit 1
fi
cp -R "$RESOURCE_BUNDLE" "$RESOURCES_DIR/"

# Bundle sing-box binary & core SRS rule sets inside Tizi.app for 100% standalone operation
VENDOR_SINGBOX="$ROOT_DIR/vendor/bin/sing-box"
VENDOR_RULES="$ROOT_DIR/vendor/rules"
if [[ ! -x "$VENDOR_SINGBOX" ]]; then
  echo "Error: Standalone sing-box binary missing at $VENDOR_SINGBOX"
  echo "Run ./scripts/fetch-vendor.sh first to download sing-box and rule sets."
  exit 1
fi
cp -f "$VENDOR_SINGBOX" "$RESOURCES_DIR/bin/sing-box"
chmod +x "$RESOURCES_DIR/bin/sing-box"

for required_rule in geosite-cn.srs geosite-private.srs geosite-category-ads-all.srs geoip-cn.srs; do
  if [[ ! -s "$VENDOR_RULES/$required_rule" ]]; then
    echo "Error: Rule set missing at $VENDOR_RULES/$required_rule" >&2
    echo "Run ./scripts/fetch-vendor.sh first to download sing-box and rule sets." >&2
    exit 1
  fi
done
cp -f "$VENDOR_RULES"/*.srs "$RESOURCES_DIR/rules/"

# Bundle Tizi and upstream third-party license texts inside Tizi.app
VENDOR_LICENSES="$ROOT_DIR/vendor/licenses"
for required_license in GPL-3.0.txt sing-box-LICENSE.txt sing-geosite-LICENSE.txt sing-geoip-LICENSE.txt; do
  if [[ ! -s "$VENDOR_LICENSES/$required_license" ]]; then
    echo "Error: Third-party license file missing at $VENDOR_LICENSES/$required_license"
    echo "Run ./scripts/fetch-vendor.sh first to download sing-box, rule sets, and upstream licenses."
    exit 1
  fi
done
cp -f "$ROOT_DIR/LICENSE" "$RESOURCES_DIR/Licenses/Tizi-LICENSE.txt"
cp -f "$ROOT_DIR/THIRD_PARTY_NOTICES.md" "$RESOURCES_DIR/Licenses/THIRD_PARTY_NOTICES.md"
cp -f "$VENDOR_LICENSES"/*.txt "$RESOURCES_DIR/Licenses/"

# Compile the layered icon and the .icns used by older macOS versions and the DMG.
xcrun actool "$ROOT_DIR/Sources/Tizi/AppIcon.icon" \
  --platform macosx --target-device mac --minimum-deployment-target 14.0 \
  --app-icon AppIcon --compile "$RESOURCES_DIR" \
  --output-partial-info-plist "$BUILD_DIR/AppIcon.plist" \
  --output-format human-readable-text --warnings --notices

cat > "$CONTENTS/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleLocalizations</key>
    <array>
        <string>zh_CN</string>
        <string>en</string>
    </array>
    <key>CFBundleExecutable</key>
    <string>$APP_NAME</string>
    <key>CFBundleIdentifier</key>
    <string>$BUNDLE_ID</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>$APP_NAME</string>
    <key>CFBundleDisplayName</key>
    <string>$APP_NAME</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$APP_VERSION</string>
    <key>CFBundleVersion</key>
    <string>$BUILD_NUMBER</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsArbitraryLoads</key>
        <true/>
    </dict>
</dict>
</plist>
EOF

/usr/libexec/PlistBuddy -c "Merge '$BUILD_DIR/AppIcon.plist'" "$CONTENTS/Info.plist"
plutil -lint "$CONTENTS/Info.plist"

echo "==> Signing embedded executables and $APP_BUNDLE..."
IDENTITY=""
if [[ "$FORCE_ADHOC" -eq 0 ]]; then
  if [[ -n "${TIZI_SIGN_IDENTITY:-}" ]]; then
    IDENTITY="$TIZI_SIGN_IDENTITY"
  else
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/"Apple Development: / && !chosen {print $2; chosen=1}' || true)"
  fi
fi
if [[ -n "$IDENTITY" ]]; then
  codesign --force --options runtime --sign "$IDENTITY" "$RESOURCES_DIR/bin/sing-box"
  HELPER_PLIST="$CONTENTS/Library/LaunchDaemons/$HELPER_ID.plist"
  mkdir -p "$(dirname "$HELPER_PLIST")"
  cp "$(dirname "$BIN_PATH")/$HELPER_NAME" "$MACOS_DIR/$HELPER_NAME"
  cat > "$HELPER_PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>Label</key><string>$HELPER_ID</string>
    <key>BundleProgram</key><string>Contents/MacOS/$HELPER_NAME</string>
    <key>MachServices</key><dict><key>$HELPER_ID</key><true/></dict>
    <key>RunAtLoad</key><true/>
</dict>
</plist>
EOF
  plutil -lint "$HELPER_PLIST"
  codesign --force --options runtime --identifier "$HELPER_ID" --sign "$IDENTITY" "$MACOS_DIR/$HELPER_NAME"
  codesign --force --options runtime --sign "$IDENTITY" "$APP_BUNDLE"
else
  echo "==> Using ad-hoc signing (interactive system proxy authorization)."
  codesign --force --sign - "$RESOURCES_DIR/bin/sing-box"
  codesign --force --sign - "$APP_BUNDLE"
fi
codesign --verify --deep --strict "$APP_BUNDLE"

echo "==> Done! Standalone app bundle created at: $APP_BUNDLE ($APP_VERSION, build $BUILD_NUMBER)"

if [[ "$INSTALL_APP" -eq 1 ]]; then
  echo "==> Installing to /Applications/$APP_NAME.app..."
  rm -rf "/Applications/$APP_NAME.app"
  cp -R "$APP_BUNDLE" "/Applications/$APP_NAME.app"
  touch "/Applications/$APP_NAME.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/$APP_NAME.app" || true
  echo "==> Installed: /Applications/$APP_NAME.app"
fi
