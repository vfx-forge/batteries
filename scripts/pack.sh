#!/usr/bin/env bash
# builds the release rbxm from release.project.json, one folder Studio can insert; the sdk's types are not in it, the plugin writes them
set -euo pipefail

cd "$(dirname "$0")/.."

out="${1:-VFXForgeBatteries.rbxm}"

mise exec -- rojo build release.project.json -o "$out"
echo "wrote $out"
