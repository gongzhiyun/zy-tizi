#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_BIN_DIR="$ROOT_DIR/vendor/bin"
VENDOR_RULES_DIR="$ROOT_DIR/vendor/rules"
SING_BOX_VERSION="${SING_BOX_VERSION:-1.14.10}"
FORCE=0

for arg in "$@"; do
  case "$arg" in
    --force) FORCE=1 ;;
    *)
      echo "Usage: $0 [--force]" >&2
      exit 1
      ;;
  esac
done

case "$(uname -m)" in
  arm64|aarch64) GO_ARCH="arm64" ;;
  x86_64) GO_ARCH="amd64" ;;
  *)
    echo "Unsupported architecture: $(uname -m)" >&2
    exit 1
    ;;
esac

mkdir -p "$VENDOR_BIN_DIR" "$VENDOR_RULES_DIR"

SING_BOX_BIN="$VENDOR_BIN_DIR/sing-box"
if [[ "$FORCE" -eq 1 || ! -x "$SING_BOX_BIN" ]]; then
  ARCHIVE_NAME="sing-box-${SING_BOX_VERSION}-darwin-${GO_ARCH}"
  TAR_URL="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/${ARCHIVE_NAME}.tar.gz"
  TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tizi-vendor.XXXXXX")"
  trap 'rm -rf "$TMP_DIR"' EXIT

  echo "==> Downloading sing-box v${SING_BOX_VERSION} (darwin/${GO_ARCH})..."
  curl -fL --retry 3 --retry-delay 2 "$TAR_URL" -o "$TMP_DIR/sing-box.tar.gz"
  tar -xzf "$TMP_DIR/sing-box.tar.gz" -C "$TMP_DIR"
  cp -f "$TMP_DIR/${ARCHIVE_NAME}/sing-box" "$SING_BOX_BIN"
  chmod +x "$SING_BOX_BIN"
  echo "==> Installed sing-box: $("$SING_BOX_BIN" version | head -n 1)"
else
  echo "==> sing-box already present: $("$SING_BOX_BIN" version | head -n 1)"
fi

fetch_rule() {
  local filename="$1"
  local url="$2"
  local target="$VENDOR_RULES_DIR/$filename"
  if [[ "$FORCE" -eq 0 && -s "$target" ]]; then
    echo "==> Rule already present: $filename"
    return
  fi
  echo "==> Downloading $filename..."
  local tmp="${target}.tmp"
  curl -fL --retry 3 --retry-delay 2 "$url" -o "$tmp"
  if [[ "$(head -c 3 "$tmp")" != "SRS" ]]; then
    rm -f "$tmp"
    echo "Error: Downloaded $filename does not have a valid SRS header" >&2
    exit 1
  fi
  mv -f "$tmp" "$target"
}

fetch_rule "geosite-cn.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs"
fetch_rule "geosite-private.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs"
fetch_rule "geosite-category-ads-all.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs"
fetch_rule "geoip-cn.srs" "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs"
fetch_rule "geoip-private.srs" "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-private.srs"

echo "==> Vendor assets ready in $ROOT_DIR/vendor/"
