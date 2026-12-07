#!/usr/bin/env bash
# builds the release rbxm from release.project.json, one folder Studio can insert; the sdk's types are not in it, the plugin writes them
# the folder is stamped with VERSION (or the vX.Y.Z tag at HEAD) as its Version attribute
set -euo pipefail

cd "$(dirname "$0")/.."

out="${1:-VFXForgeBatteries.rbxm}"
version="${VERSION:-$(git describe --tags --exact-match 2>/dev/null || true)}"
version="${version#v}"

if [ -z "$version" ]; then
  echo "no VERSION and no tag at HEAD: the folder carries no Version" >&2
  mise exec -- rojo build release.project.json -o "$out"
else
  # beside release.project.json, so its paths resolve the same
  stamped=".release.stamped.project.json"
  trap 'rm -f "$stamped"' EXIT
  mise exec -- lune run scripts/stamp-project.luau "$version" "$stamped"
  mise exec -- rojo build "$stamped" -o "$out"
fi

echo "wrote $out${version:+ (v$version)}"
