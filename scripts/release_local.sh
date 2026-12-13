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
  rm -rf /Applications/Plezy.app
  cp -R "$built_app" /Applications/Plezy.app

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

resolve_next_tag() {
  local base_ver
  base_ver="$(awk '/^version:/ { split($2, a, "+"); print a[1]; exit }' pubspec.yaml)"
  local prefix="v${base_ver}-infuse."
  local max_n=0
  while IFS= read -r tag; do
    [[ "$tag" == "${prefix}"* ]] || continue
    local n="${tag#"$prefix"}"
    if [[ "$n" =~ ^[0-9]+$ ]] && (( n > max_n )); then
      max_n="$n"
    fi
  done < <(git tag -l "${prefix}*")
  echo "${prefix}$((max_n + 1))"
}

publish_github_release() {
  local tag="$1"
  local ipa_path="$REPO_ROOT/build/ios/ipa/plezy-ios.ipa"
  [[ -f "$ipa_path" ]] || { echo "Error: $ipa_path not found (run with --ios to build it)" >&2; exit 1; }

  if [[ "$tag" == "auto" ]]; then
    tag="$(resolve_next_tag)"
  fi

  local branch
  branch="$(git rev-parse --abbrev-ref HEAD)"
  local commit_short
  commit_short="$(git rev-parse --short HEAD)"
  local remote_url
  remote_url="$(git remote get-url origin)"
  local repo_slug
  repo_slug="$(echo "$remote_url" | sed -E 's#^https?://github\.com/##; s#^git@github\.com:##; s#\.git$##')"

  echo "==> Creating and pushing tag $tag ($branch @ $commit_short)..."
  if ! git rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
    git tag -a "$tag" -m "Plezy $tag"
  fi
  git push origin "refs/tags/$tag:refs/tags/$tag"

  echo "==> Publishing GitHub Release $tag on $repo_slug..."
  RELEASE_TAG_ENV="$tag" \
  RELEASE_BRANCH_ENV="$branch" \
  RELEASE_REPO_ENV="$repo_slug" \
  RELEASE_IPA_ENV="$ipa_path" \
  RELEASE_NOTES_ENV="$RELEASE_NOTES" \
  python3 - <<'PY'
import json, os, subprocess, urllib.parse, urllib.request

tag = os.environ['RELEASE_TAG_ENV']
branch = os.environ['RELEASE_BRANCH_ENV']
repo = os.environ['RELEASE_REPO_ENV']
ipa_path = os.environ['RELEASE_IPA_ENV']
notes = os.environ['RELEASE_NOTES_ENV'].strip()

if not notes:
    recent = subprocess.run(
        ['git', 'log', '-n', '5', '--pretty=format:- %s (%h)'],
        text=True, capture_output=True, check=True,
    ).stdout.strip()
    notes = (
        'Universal iPhone + iPad unsigned release IPA (`plezy-ios.ipa`).\n\n'
        '### Recent commits\n'
        f'{recent}\n'
    )

cred = subprocess.run(
    ['git', 'credential', 'fill'],
    input='protocol=https\nhost=github.com\n\n',
    text=True, capture_output=True, check=True,
).stdout
token = None
for line in cred.splitlines():
    if line.startswith('password='):
        token = line.split('=', 1)[1]
        break
assert token, 'No GitHub token found via git credential fill'

headers = {
    'Authorization': f'Bearer {token}',
    'Accept': 'application/vnd.github+json',
    'User-Agent': 'plezy-release-local',
    'X-GitHub-Api-Version': '2022-11-28',
}

payload = json.dumps({
    'tag_name': tag,
    'target_commitish': branch,
    'name': f'Plezy {tag}',
    'body': notes,
    'draft': False,
    'prerelease': False,
}).encode('utf-8')

req = urllib.request.Request(
    f'https://api.github.com/repos/{repo}/releases',
    data=payload,
    headers={**headers, 'Content-Type': 'application/json'},
    method='POST',
)
with urllib.request.urlopen(req, timeout=60) as resp:
    rel = json.loads(resp.read().decode('utf-8'))

upload_url = rel['upload_url'].split('{', 1)[0] + '?' + urllib.parse.urlencode({'name': 'plezy-ios.ipa'})
with open(ipa_path, 'rb') as f:
    ipa_bytes = f.read()

upload_req = urllib.request.Request(
    upload_url,
    data=ipa_bytes,
    headers={
        **headers,
        'Content-Type': 'application/octet-stream',
        'Content-Length': str(len(ipa_bytes)),
    },
    method='POST',
)
with urllib.request.urlopen(upload_req, timeout=300) as resp:
    asset = json.loads(resp.read().decode('utf-8'))

print('RELEASE_URL:', rel['html_url'])
print('ASSET_NAME:', asset['name'])
print('ASSET_SIZE:', asset['size'])
print('DOWNLOAD_URL:', asset['browser_download_url'])
PY
}

if [[ "$BUILD_MACOS" == "true" ]]; then
  build_and_install_macos
fi

if [[ "$BUILD_IOS" == "true" ]]; then
  build_ios_ipa
fi

if [[ -n "$RELEASE_TAG" ]]; then
  publish_github_release "$RELEASE_TAG"
fi
