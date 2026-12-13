#!/usr/bin/env bash
# Publishes the version in pubspec.yaml as a GitHub Release, which every
# phone's Remora then offers under Settings › Updates.
#
#   tool/release.sh "What changed, in a line or two"
#
# Run from app/ (or anywhere: it moves there) in Git Bash, after bumping
# `version` in pubspec.yaml, committing, and pushing.
set -euo pipefail
cd "$(dirname "$0")/.."

repo=camsvn/remora
notes="${1:?Usage: tool/release.sh \"What changed\"}"

if [ -n "$(git status --porcelain)" ]; then
  echo "Commit or stash your changes first: the release must match a commit." >&2
  exit 1
fi
git fetch -q origin
if [ -z "$(git branch -r --contains HEAD)" ]; then
  echo "Push this commit to GitHub first." >&2
  exit 1
fi

version=$(sed -n 's/^version: *\([^+ ]*\).*/\1/p' pubspec.yaml)
tag="v$version"
if gh release view "$tag" -R "$repo" >/dev/null 2>&1; then
  echo "$tag is already released. Bump version in pubspec.yaml first." >&2
  exit 1
fi

fvm flutter build apk --release --target-platform android-arm64

out=build/release
apk="remora-$version.apk"
mkdir -p "$out"
cp build/app/outputs/flutter-apk/app-release.apk "$out/$apk"
(cd "$out" && sha256sum "$apk" > "$apk.sha256")

gh release create "$tag" -R "$repo" \
  --target "$(git rev-parse HEAD)" \
  --title "Remora $version" \
  --notes "$notes" \
  "$out/$apk" "$out/$apk.sha256"
echo "Released $tag. Phones see it the next time Remora opens (within 12 hours) or from Settings › Updates."
