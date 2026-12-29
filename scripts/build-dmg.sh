#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
APP_NAME="Tizi"
BUILD_DIR="$ROOT_DIR/build"
APP_BUNDLE="$BUILD_DIR/$APP_NAME.app"
REUSE_APP=0
BUILD_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reuse-app)
      REUSE_APP=1
      shift
      ;;
    --adhoc)
      BUILD_ARGS+=("--adhoc")
      shift
      ;;
    --version)
      if [[ $# -lt 2 || -z "${2:-}" ]]; then
        echo "Error: --version requires a value" >&2
        exit 1
      fi
      BUILD_ARGS+=("--version" "$2")
      shift 2
      ;;
    *)
      echo "Usage: $0 [--reuse-app] [--adhoc] [--version X.Y.Z]" >&2
      exit 1
      ;;
  esac
done

if [[ "$REUSE_APP" -eq 0 || ! -d "$APP_BUNDLE" ]]; then
  "$ROOT_DIR/scripts/build-app.sh" "${BUILD_ARGS[@]}"
fi

if [[ ! -d "$APP_BUNDLE" ]]; then
  echo "Error: App bundle missing at $APP_BUNDLE" >&2
  exit 1
fi

VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist" 2>/dev/null || echo "1.0.0")"
ARCH="$(uname -m)"
DMG_NAME="${APP_NAME}-${VERSION}-${ARCH}.dmg"
DMG_PATH="$BUILD_DIR/$DMG_NAME"
SHA_PATH="${DMG_PATH}.sha256"
STAGING_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tizi-dmg-staging.XXXXXX")"
TMP_RW_DMG="$BUILD_DIR/${APP_NAME}-rw-$$.dmg"
MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tizi-dmg-mount.XXXXXX")"
MOUNT_DIR="$(cd "$MOUNT_DIR" && pwd -P)"

detach_dmg() {
  local target="$1"
  local attempt
  for attempt in 1 2 3; do
    if hdiutil detach "$target" -quiet; then
      return 0
    fi
    sleep 2
  done
  hdiutil detach "$target" -force -quiet
}

cleanup() {
  if mount | grep -q "on $MOUNT_DIR "; then
    detach_dmg "$MOUNT_DIR" || true
  fi
  rm -rf "$STAGING_DIR" "$MOUNT_DIR" "$TMP_RW_DMG"
}
trap cleanup EXIT

echo "==> Staging $APP_NAME $VERSION ($ARCH) for DMG..."
ditto "$APP_BUNDLE" "$STAGING_DIR/$APP_NAME.app"
ln -s /Applications "$STAGING_DIR/Applications"

# Copy volume icon if AppIcon.icns exists
if [[ -f "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
  cp "$APP_BUNDLE/Contents/Resources/AppIcon.icns" "$STAGING_DIR/.VolumeIcon.icns"
fi

# Strip any extended attributes (e.g. quarantine / provenance) from staging copy
xattr -cr "$STAGING_DIR/$APP_NAME.app" 2>/dev/null || true

rm -f "$DMG_PATH" "$SHA_PATH" "$TMP_RW_DMG"

echo "==> Creating read-write disk image..."
CREATE_OK=0
for attempt in 1 2 3; do
  if hdiutil create \
    -volname "$APP_NAME" \
    -srcfolder "$STAGING_DIR" \
    -ov \
    -format UDRW \
    -fs HFS+ \
    "$TMP_RW_DMG" >/dev/null; then
    CREATE_OK=1
    break
  fi
  echo "hdiutil create attempt $attempt failed, retrying..." >&2
  rm -f "$TMP_RW_DMG"
  sleep 2
done
if [[ "$CREATE_OK" -ne 1 ]]; then
  echo "Error: Failed to create read-write disk image" >&2
  exit 1
fi

echo "==> Configuring volume icon and metadata..."
hdiutil attach "$TMP_RW_DMG" -mountpoint "$MOUNT_DIR" -nobrowse -quiet
if [[ -f "$MOUNT_DIR/.VolumeIcon.icns" ]] && command -v SetFile >/dev/null 2>&1; then
  SetFile -c icnC "$MOUNT_DIR/.VolumeIcon.icns" || true
  SetFile -a C "$MOUNT_DIR" || true
fi
rm -rf "$MOUNT_DIR/.fseventsd" "$MOUNT_DIR/.Trashes" 2>/dev/null || true
sync
detach_dmg "$MOUNT_DIR"

echo "==> Compressing final DMG to $DMG_PATH..."
hdiutil convert \
  "$TMP_RW_DMG" \
  -format ULFO \
  -o "$DMG_PATH" >/dev/null

echo "==> Verifying DMG integrity and embedded app signature..."
hdiutil verify "$DMG_PATH" >/dev/null
hdiutil attach "$DMG_PATH" -mountpoint "$MOUNT_DIR" -nobrowse -readonly -quiet
codesign --verify --deep --strict "$MOUNT_DIR/$APP_NAME.app"
[[ -L "$MOUNT_DIR/Applications" ]] || { echo "Error: Applications symlink missing in DMG" >&2; exit 1; }
ls -la "$MOUNT_DIR"
detach_dmg "$MOUNT_DIR"

SIZE="$(du -h "$DMG_PATH" | awk '{print $1}')"
SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"
printf "%s  %s\n" "$SHA256" "$DMG_NAME" > "$SHA_PATH"
echo "==> Done! Created $DMG_PATH ($SIZE)"
echo "==> Checksum saved to $SHA_PATH"
echo "SHA-256: $SHA256"
