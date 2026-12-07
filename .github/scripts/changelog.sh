#!/usr/bin/env bash
# the commits since the previous version tag, as the release page's notes
set -euo pipefail

REPO="vfx-forge/batteries"
TO_TAG="${1:-$(git describe --tags --abbrev=0)}"
FROM_TAG="$(git tag --list 'v*' --sort=-version:refname | grep -vx "$TO_TAG" | head -1 || true)"

if [ -z "$FROM_TAG" ]; then
  FROM_TAG="$(git rev-list --max-parents=0 HEAD)"
fi

echo "## Commits"
echo ""
git log "${FROM_TAG}..${TO_TAG}" --pretty=format:"- %s ([%h](https://github.com/${REPO}/commit/%H))" --no-merges
echo ""
echo ""
echo "[**Full Changelog**](https://github.com/${REPO}/compare/${FROM_TAG}...${TO_TAG})"
