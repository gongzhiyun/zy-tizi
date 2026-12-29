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
  VERSION="$TARGET_VERSION"
else
  VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION")"
fi

TAG="v${VERSION}"
ARCH="$(uname -m)"

if [[ "$CREATE_TAG" -eq 1 ]]; then
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo "Error: Not inside a git repository; cannot create tag $TAG" >&2
    exit 1
  fi
  if [[ -n "$(git status --porcelain)" ]]; then
    echo "Error: Working tree has uncommitted changes; commit or stash them before using --tag" >&2
    exit 1
  fi
  if git rev-parse "$TAG" >/dev/null 2>&1; then
    echo "Error: Git tag $TAG already exists" >&2
    exit 1
  fi
fi

VERSION_NEEDS_UPDATE=0
if [[ -n "$TARGET_VERSION" ]]; then
  CURRENT_VERSION="$(tr -d '[:space:]' < "$ROOT_DIR/VERSION" || true)"
  if [[ "$CURRENT_VERSION" != "$TARGET_VERSION" ]]; then
    VERSION_NEEDS_UPDATE=1
  fi
fi

if [[ "$SKIP_TESTS" -eq 0 ]]; then
  echo "==> Running unit tests..."
  swift test
fi

BUILD_ENV=()
if [[ "$CREATE_TAG" -eq 1 && "$VERSION_NEEDS_UPDATE" -eq 1 ]]; then
  NEXT_BUILD_NUMBER=$(( $(git rev-list --count HEAD) + 1 ))
  BUILD_ENV=("TIZI_BUILD_NUMBER=$NEXT_BUILD_NUMBER")
fi

echo "==> Packaging release DMG for $TAG ($ARCH)..."
if [[ -n "$SIGN_FLAG" ]]; then
  env "${BUILD_ENV[@]}" "$ROOT_DIR/scripts/build-dmg.sh" "$SIGN_FLAG" --version "$VERSION"
else
  env "${BUILD_ENV[@]}" "$ROOT_DIR/scripts/build-dmg.sh" --version "$VERSION"
fi

if [[ "$VERSION_NEEDS_UPDATE" -eq 1 ]]; then
  printf "%s\n" "$TARGET_VERSION" > "$ROOT_DIR/VERSION"
  echo "==> Updated VERSION to $TARGET_VERSION"
  if [[ "$CREATE_TAG" -eq 1 ]]; then
    git add VERSION
    git commit -m "chore(release): bump version to $TAG"
  fi
fi

if [[ "$CREATE_TAG" -eq 1 ]]; then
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
