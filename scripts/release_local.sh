#!/usr/bin/env bash
set -euo pipefail

# Build, install, and optionally publish local Plezy builds on macOS.
#
# Usage:
#   ./scripts/release_local.sh                       # Build & install macOS app + build iOS IPA
#   ./scripts/release_local.sh --macos               # Build & replace /Applications/Plezy.app only
#   ./scripts/release_local.sh --ios                 # Build build/ios/ipa/plezy-ios.ipa only
#   ./scripts/release_local.sh --release auto        # Build macOS + iOS, tag next vX.Y.Z-infuse.N, publish GitHub Release with IPA
#   ./scripts/release_local.sh --ios --release v2.26.0-infuse.6 --notes "Release summary"
#   ./scripts/release_local.sh --no-launch --macos   # Replace /Applications/Plezy.app without relaunching

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$REPO_ROOT"

BUILD_MACOS=false
BUILD_IOS=false
RELEASE_TAG=""
RELEASE_NOTES=""
LAUNCH_MACOS=true
EXPLICIT_TARGET=false

usage() {
  cat <<'EOF'
Usage: ./scripts/release_local.sh [options]

Targets (if neither --macos nor --ios is given, both run):
  --macos                Build macOS release app and replace /Applications/Plezy.app
  --ios                  Build unsigned universal iPhone+iPad IPA (build/ios/ipa/plezy-ios.ipa)

Options:
  --release <tag|auto>   Create/push git tag and publish a GitHub Release with plezy-ios.ipa
                         Use "auto" to pick the next v<pubspec>-infuse.<N> tag.
  --notes <text>         Optional release notes body for GitHub Release
  --no-launch            Do not relaunch /Applications/Plezy.app after replacing it
  -h, --help             Show this help message
EOF
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --macos)
      BUILD_MACOS=true
      EXPLICIT_TARGET=true
      shift
      ;;
    --ios)
      BUILD_IOS=true
      EXPLICIT_TARGET=true
      shift
      ;;
    --release)
      [[ $# -ge 2 ]] || { echo "Error: --release requires a tag or 'auto'" >&2; exit 1; }
      RELEASE_TAG="$2"
      shift 2
      ;;
    --notes)
      [[ $# -ge 2 ]] || { echo "Error: --notes requires text" >&2; exit 1; }
      RELEASE_NOTES="$2"
      shift 2
      ;;
    --no-launch)
      LAUNCH_MACOS=false
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown option: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ "$EXPLICIT_TARGET" == "false" ]]; then
  BUILD_MACOS=true
  BUILD_IOS=true
fi

restore_lockfiles() {
  local f
  for f in \
    pubspec.lock \
    ios/Podfile.lock \
    macos/Podfile.lock \
    macos/Flutter/ephemeral/FlutterGeneratedPluginSwiftPackage/Package.resolved \
    macos/Runner.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved; do
    if git ls-files --error-unmatch "$f" >/dev/null 2>&1; then
      git checkout -- "$f" 2>/dev/null || true
    fi
  done
}

build_and_install_macos() {
  echo "==> Building macOS release app..."
  flutter build macos --release --dart-define=SUPPORTER_MODE=unlocked
  restore_lockfiles

  local built_app="$REPO_ROOT/build/macos/Build/Products/Release/Plezy.app"
  [[ -d "$built_app" ]] || { echo "Error: expected $built_app" >&2; exit 1; }

  echo "==> Installing $built_app to /Applications/Plezy.app..."
  pkill -x Plezy 2>/dev/null || true
  sleep 1
  python3 scripts/install_macos.py

  if [[ "$LAUNCH_MACOS" == "true" ]]; then
    echo "==> Launching /Applications/Plezy.app..."
    open /Applications/Plezy.app
  fi
  echo "✓ Installed /Applications/Plezy.app"
}

build_ios_ipa() {
  echo "==> Building universal iOS release app (unsigned)..."
  flutter build ios --release --no-codesign --dart-define=SUPPORTER_MODE=unlocked
  restore_lockfiles

  local built_app="$REPO_ROOT/build/ios/iphoneos/Plezy.app"
  [[ -d "$built_app" ]] || { echo "Error: expected $built_app" >&2; exit 1; }

  echo "==> Packaging build/ios/ipa/plezy-ios.ipa..."
  rm -rf "$REPO_ROOT/build/ios/ipa/Payload" "$REPO_ROOT/build/ios/ipa/plezy-ios.ipa"
  mkdir -p "$REPO_ROOT/build/ios/ipa/Payload"
  cp -R "$built_app" "$REPO_ROOT/build/ios/ipa/Payload/Plezy.app"
  (cd "$REPO_ROOT/build/ios/ipa" && zip -qr plezy-ios.ipa Payload)
  rm -rf "$REPO_ROOT/build/ios/ipa/Payload"
  ls -lh "$REPO_ROOT/build/ios/ipa/plezy-ios.ipa"
}

if [[ -n "$RELEASE_TAG" ]]; then
  [[ "$BUILD_IOS" == "true" ]] || { echo "A release requires a fresh iOS build." >&2; exit 1; }
  [[ -z "$(git status --porcelain)" ]] || { echo "Commit changes before publishing an IPA." >&2; exit 1; }
  RELEASE_COMMIT="$(git rev-parse HEAD)"
fi

if [[ "$BUILD_MACOS" == "true" ]]; then
  build_and_install_macos
fi

if [[ "$BUILD_IOS" == "true" ]]; then
  build_ios_ipa
fi

if [[ -n "$RELEASE_TAG" ]]; then
  python3 scripts/publish_ios.py "$RELEASE_TAG" "$RELEASE_COMMIT" "$RELEASE_NOTES"
fi
