#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_BIN_DIR="$ROOT_DIR/vendor/bin"
VENDOR_RULES_DIR="$ROOT_DIR/vendor/rules"
VENDOR_LICENSES_DIR="$ROOT_DIR/vendor/licenses"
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

mkdir -p "$VENDOR_BIN_DIR" "$VENDOR_RULES_DIR" "$VENDOR_LICENSES_DIR"

TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/tizi-vendor.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT

SING_BOX_BIN="$VENDOR_BIN_DIR/sing-box"
INSTALLED_VERSION=""
if [[ -x "$SING_BOX_BIN" ]]; then
  INSTALLED_VERSION="$("$SING_BOX_BIN" version 2>/dev/null | awk 'NR==1 {print $3}' || true)"
fi
if [[ "$FORCE" -eq 1 || ! -x "$SING_BOX_BIN" || "$INSTALLED_VERSION" != "$SING_BOX_VERSION" ]]; then
  ARCHIVE_NAME="sing-box-${SING_BOX_VERSION}-darwin-${GO_ARCH}"
  TAR_URL="https://github.com/SagerNet/sing-box/releases/download/v${SING_BOX_VERSION}/${ARCHIVE_NAME}.tar.gz"

  echo "==> Downloading sing-box v${SING_BOX_VERSION} (darwin/${GO_ARCH})..."
  curl -fL --retry 3 --retry-delay 2 --retry-all-errors --connect-timeout 20 --max-time 300 "$TAR_URL" -o "$TMP_DIR/sing-box.tar.gz"
  tar -xzf "$TMP_DIR/sing-box.tar.gz" -C "$TMP_DIR"
  cp -f "$TMP_DIR/${ARCHIVE_NAME}/sing-box" "$SING_BOX_BIN"
  chmod +x "$SING_BOX_BIN"
  echo "==> Installed sing-box: $("$SING_BOX_BIN" version | awk 'NR==1')"
else
  echo "==> sing-box already present: $("$SING_BOX_BIN" version | awk 'NR==1')"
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
  local tmp="$TMP_DIR/${filename}.tmp"
  curl -fL --retry 3 --retry-delay 2 --retry-all-errors --connect-timeout 20 --max-time 120 "$url" -o "$tmp"
  if [[ "$(head -c 3 "$tmp")" != "SRS" ]]; then
    echo "Error: Downloaded $filename does not have a valid SRS header" >&2
    exit 1
  fi
  mv -f "$tmp" "$target"
}

fetch_license() {
  local filename="$1"
  local expected_marker="$2"
  shift 2
  local target="$VENDOR_LICENSES_DIR/$filename"
  if [[ "$FORCE" -eq 0 && -s "$target" ]]; then
    echo "==> License already present: $filename"
    return
  fi
  echo "==> Downloading $filename..."
  local tmp="$TMP_DIR/${filename}.tmp"
  local url
  for url in "$@"; do
    if curl -fL --retry 3 --retry-delay 2 --retry-all-errors --connect-timeout 20 --max-time 120 "$url" -o "$tmp" \
      && grep -q "$expected_marker" "$tmp"; then
      mv -f "$tmp" "$target"
      return
    fi
  done
  echo "Error: Failed to download valid $filename containing '$expected_marker'" >&2
  exit 1
}

PIDS=()
fetch_rule "geosite-cn.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-cn.srs" & PIDS+=($!)
fetch_rule "geosite-private.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-private.srs" & PIDS+=($!)
fetch_rule "geosite-category-ads-all.srs" "https://raw.githubusercontent.com/SagerNet/sing-geosite/rule-set/geosite-category-ads-all.srs" & PIDS+=($!)
fetch_rule "geoip-cn.srs" "https://raw.githubusercontent.com/SagerNet/sing-geoip/rule-set/geoip-cn.srs" & PIDS+=($!)

fetch_license "GPL-3.0.txt" "GNU GENERAL PUBLIC LICENSE" \
  "https://raw.githubusercontent.com/spdx/license-list-data/main/text/GPL-3.0-or-later.txt" \
  "https://www.gnu.org/licenses/gpl-3.0.txt" & PIDS+=($!)
fetch_license "sing-box-LICENSE.txt" "GNU General Public License" \
  "https://raw.githubusercontent.com/SagerNet/sing-box/v${SING_BOX_VERSION}/LICENSE" & PIDS+=($!)
fetch_license "sing-geosite-LICENSE.txt" "GNU General Public License" \
  "https://raw.githubusercontent.com/SagerNet/sing-geosite/main/LICENSE" & PIDS+=($!)
fetch_license "sing-geoip-LICENSE.txt" "GNU General Public License" \
  "https://raw.githubusercontent.com/SagerNet/sing-geoip/main/LICENSE" & PIDS+=($!)

FAILED=0
for pid in "${PIDS[@]}"; do
  if ! wait "$pid"; then
    FAILED=1
  fi
done
if [[ "$FAILED" -ne 0 ]]; then
  echo "Error: One or more vendor downloads failed" >&2
  exit 1
fi

echo "==> Vendor assets ready in $ROOT_DIR/vendor/"
