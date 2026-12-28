#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
CREATE_TAG=0
SKIP_TESTS=0
SIGN_FLAG="--adhoc"
TARGET_VERSION=""

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tag)
      CREATE_TAG=1
      shift
      ;;
    --skip-tests)
      SKIP_TESTS=1
      shift
      ;;
    --dev-sign)
      SIGN_FLAG=""
      shift
      ;;
    --adhoc)
      SIGN_FLAG="--adhoc"
      shift
      ;;
    -*)
      echo "Usage: $0 [X.Y.Z] [--tag] [--skip-tests] [--adhoc|--dev-sign]" >&2
      exit 1
      ;;
    *)
      TARGET_VERSION="${1#v}"
      shift
      ;;
  esac
done

cd "$ROOT_DIR"

if [[ -n "$TARGET_VERSION" ]]; then
  if [[ ! "$TARGET_VERSION" =~ ^[0-9]+\.[0-9]+\.[0-9]+([-.][0-9A-Za-z.]+)?$ ]]; then
    echo "Error: Invalid SemVer version '$TARGET_VERSION'" >&2
    exit 1
  fi
  printf "%s\n" "$TARGET_VERSION" > "$ROOT_DIR/VERSION"
  echo "==> Updated VERSION to $TARGET_VERSION"
fi

VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
TAG="v${VERSION}"
ARCH="$(uname -m)"

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "==> Running unit tests..."
  swift test
fi

echo "==> Packaging release DMG for $TAG ($ARCH)..."
if [[ -n "$SIGN_FLAG" ]]; then
  "$ROOT_DIR/scripts/build-dmg.sh" "$SIGN_FLAG" --version "$VERSION"
else
  "$ROOT_DIR/scripts/build-dmg.sh" --version "$VERSION"
fi

if [[ "$CREATE_TAG" -eq 1 ]]; then
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Error: Not inside a git repository; cannot create tag $TAG" >&2
    exit 1
  fi
  if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: Git tag $TAG already exists" >&2
    exit 1
  fi
  git tag -a "$TAG" -m "Release $TAG"
  echo "==> Created annotated git tag: $TAG"
fi

DMG_PATH="$ROOT_DIR/build/Tizi-${VERSION}-${ARCH}.dmg"
SHA_PATH="${DMG_PATH}.sha256"
echo ""
echo "==> Release artifacts ready:"
echo "    $DMG_PATH"
echo "    $SHA_PATH"
echo ""
echo "Next steps:"
echo "  git push origin main --tags"
