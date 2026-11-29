#!/usr/bin/env bash
# Prints the release notes for one version: its CHANGELOG.md section, a compare link to the version
# below it, the changelog on the website, then how to install each platform it ships
# (.github/release-notes-<platform>.md). PLATFORMS (space-separated) overrides the shipped list, as
# the release workflow does when a platform is intentionally omitted.
# scripts/release_notes.sh 1.0.0
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION=${1:?usage: scripts/release_notes.sh <version>}
awk -v v="$VERSION" '
  /^## / {
    tag = $2
    gsub(/^\[|\]$/, "", tag)
    on = (tag == v)
    next
  }
  on { print }
' CHANGELOG.md | sed -e :a -e '/^\n*$/{$d;N;ba' -e '}'
PREV=$(awk -v v="$VERSION" '
  /^## / {
    tag = $2
    gsub(/^\[|\]$/, "", tag)
    if (seen && tag != "Unreleased") { print tag; exit }
    if (tag == v) seen = 1
  }
' CHANGELOG.md)
echo
echo "---"
echo
[[ -n "$PREV" ]] && echo "**Full changelog**: https://github.com/hamedhdd/dragonfly/compare/v$PREV...v$VERSION" && echo
echo "Website & changelog: https://silversky.ir/dragonfly/changelog/"
echo
for p in ${PLATFORMS:-$(scripts/release_platforms.sh "$VERSION")}; do
  sed "s/<version>/$VERSION/g" ".github/release-notes-$p.md"
  echo
done
