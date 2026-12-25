#!/bin/sh
# Regenerate every widget's screenshots against a throwaway Rex server.
#
#   scripts/screenshots.sh              # all widgets
#   scripts/screenshots.sh checklist    # one widget
#
# Each widgets/NAME/screenshots.lua writes SVGs into widgets/NAME/screenshots/,
# and resvg turns each into a PNG. Set RESVG and FONT_DIR to use your own
# resvg and fonts; otherwise they come from this repo's pinned nixpkgs (the
# flake.lock nixpkgs input: resvg, jetbrains-mono).
set -eu
. "$(dirname "$0")/lib.sh"
need_rex

# Resolve nixpkgs through the repo flake's lock, not the floating registry,
# whose nixpkgs can mismatch this machine's glibc.
REPO_ROOT=$(git -C "$(dirname "$0")" rev-parse --show-toplevel)
nix_out() {
  nix --extra-experimental-features 'nix-command flakes' build "nixpkgs#$1" \
    --inputs-from "$REPO_ROOT" --no-link --print-out-paths
}
RESVG=${RESVG:-$(command -v resvg || echo "$(nix_out resvg)/bin/resvg")}
FONT_DIR=${FONT_DIR:-$(nix_out jetbrains-mono)/share/fonts}

start_server

for dir in "$ROOT"/widgets/*/; do
  name=$(basename "$dir")
  [ $# -gt 0 ] && [ "$name" != "$1" ] && continue
  [ -e "$dir/screenshots.lua" ] || continue
  out="$dir/screenshots"
  mkdir -p "$out"
  session=$(trex new "shots-$name" --json | sed -n 's/.*"session_id": *"\([^"]*\)".*/\1/p' | head -1)
  echo "== $name"
  trex do -s "$session" "$dir/screenshots.lua" root="$ROOT" out="$out" | grep -v '^{' || true
  for svg in "$out"/*.svg; do
    "$RESVG" --use-fonts-dir "$FONT_DIR" --skip-system-fonts --font-family "JetBrains Mono" \
      --zoom 2 "$svg" "${svg%.svg}.png"
    chmod 644 "$svg" "${svg%.svg}.png"
    echo "wrote ${svg%.svg}.png"
  done
done
