#!/bin/bash
# Run this once from the project root: bash assets/fonts/download_fonts.sh

set -e
FONTS_DIR="$(dirname "$0")"

echo "⬇️  Downloading Inter v4.1..."
curl -L "https://github.com/rsms/inter/releases/download/v4.1/Inter-4.1.zip" -o "$FONTS_DIR/inter.zip"
unzip -o "$FONTS_DIR/inter.zip" -d "$FONTS_DIR/inter_tmp"

# Copy only the static desktop TTFs we need
for WEIGHT in Regular Medium SemiBold Bold; do
  # Inter 4.x places static fonts under "Inter Desktop/"
  SRC="$FONTS_DIR/inter_tmp/Inter Desktop/Inter-${WEIGHT}.ttf"
  if [ -f "$SRC" ]; then
    cp "$SRC" "$FONTS_DIR/Inter-${WEIGHT}.ttf"
    echo "  ✅ Inter-${WEIGHT}.ttf"
  else
    echo "  ⚠️  Not found at $SRC — trying alternate path..."
    ALT=$(find "$FONTS_DIR/inter_tmp" -name "Inter-${WEIGHT}.ttf" | head -1)
    if [ -n "$ALT" ]; then cp "$ALT" "$FONTS_DIR/Inter-${WEIGHT}.ttf" && echo "  ✅ Inter-${WEIGHT}.ttf (alt)"; fi
  fi
done

echo "⬇️  Downloading Space Grotesk v2.0.1..."
curl -L "https://github.com/floriankarsten/space-grotesk/releases/download/v2.0.1/SpaceGrotesk-v2.0.1.zip" -o "$FONTS_DIR/spacegrotesk.zip"
unzip -o "$FONTS_DIR/spacegrotesk.zip" -d "$FONTS_DIR/sg_tmp"

for WEIGHT in Regular Medium SemiBold Bold; do
  SRC=$(find "$FONTS_DIR/sg_tmp" -name "SpaceGrotesk-${WEIGHT}.ttf" | head -1)
  if [ -n "$SRC" ]; then
    cp "$SRC" "$FONTS_DIR/SpaceGrotesk-${WEIGHT}.ttf"
    echo "  ✅ SpaceGrotesk-${WEIGHT}.ttf"
  else
    echo "  ❌ SpaceGrotesk-${WEIGHT}.ttf NOT found"
  fi
done

# Cleanup zips and temp dirs
rm -rf "$FONTS_DIR/inter.zip" "$FONTS_DIR/inter_tmp" "$FONTS_DIR/spacegrotesk.zip" "$FONTS_DIR/sg_tmp"

echo ""
echo "✅ Done! Fonts in assets/fonts/:"
ls "$FONTS_DIR"/*.ttf 2>/dev/null | xargs -I{} basename {}
