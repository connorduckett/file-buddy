#!/bin/zsh
# Publishes a new version that File Buddy's "Check for Updates…" will find.
#
#   ./scripts/release.sh 1.2.0                      # release notes generated from commits
#   ./scripts/release.sh 1.2.0 "Added WebP output"  # your own release notes
#
# Bumps VERSION, builds the app, commits + tags vX.Y.Z, pushes, and creates a
# GitHub Release with File-Buddy.zip attached.
set -euo pipefail
cd "${0:A:h}/.."

NEW="${1:-}"
NOTES="${2:-}"
if [[ ! "$NEW" =~ '^[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
  echo "usage: $0 <version like 1.2.0> [release notes]"; exit 1
fi
if [[ -n "$(git status --porcelain)" ]]; then
  echo "Commit or stash your changes first."; exit 1
fi
if git rev-parse "v$NEW" >/dev/null 2>&1; then
  echo "v$NEW already exists."; exit 1
fi

echo "$NEW" > VERSION
if [[ -n "$(git status --porcelain VERSION)" ]]; then
  git add VERSION
  git commit -q -m "Release v$NEW"
fi
./scripts/build-app.sh

ZIP=build/File-Buddy.zip
rm -f "$ZIP"
ditto -c -k --keepParent "build/File Buddy.app" "$ZIP"

git tag "v$NEW"
git push -q
git push -q origin "v$NEW"

if [[ -n "$NOTES" ]]; then
  gh release create "v$NEW" "$ZIP" --title "File Buddy $NEW" --notes "$NOTES"
else
  gh release create "v$NEW" "$ZIP" --title "File Buddy $NEW" --generate-notes
fi
echo "Released v$NEW — File Buddy will offer it under Check for Updates…"
