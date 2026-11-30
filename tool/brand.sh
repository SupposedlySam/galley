#!/usr/bin/env bash
# Renders Galley's icons for the canvas (packages/galley_web/web) from the two sources in
# docs/brand. Every image there is made here, so change the SVGs and run this, never the PNGs.
#
# Needs rsvg-convert (librsvg) and ImageMagick 7 (`magick`). Rejected: rendering in Dart or
# Flutter. Neither draws SVG without a package, and the icons change too rarely to justify one.
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
brand="$root/docs/brand"
web="$root/packages/galley_web/web"
ink='#161A23'

work="$(mktemp -d)"
trap 'find "$work" -delete' EXIT

# PNGs carry no creation time, so rendering the same SVG twice gives the same bytes.
png() { magick "$1" -strip -depth 8 -define png:exclude-chunks=date,time "$2"; }
svg() { rsvg-convert -w "$2" -h "$2" "$1" -o "$work/$3.png"; png "$work/$3.png" "$4"; }

# Small sizes come from the favicon's drawing, which leaves out the proof's lines.
cp "$brand/galley-favicon.svg" "$web/favicon.svg"
svg "$brand/galley-favicon.svg" 32 f32 "$web/favicon.png"

# favicon.ico, for whatever asks /favicon.ico without reading the page (link previews and
# bookmarks): 16 and 32 from the favicon's drawing, and 48 from the mark.
rsvg-convert -w 16 -h 16 "$brand/galley-favicon.svg" -o "$work/i16.png"
rsvg-convert -w 32 -h 32 "$brand/galley-favicon.svg" -o "$work/i32.png"
rsvg-convert -w 48 -h 48 "$brand/galley-mark.svg" -o "$work/i48.png"
magick "$work/i16.png" "$work/i32.png" "$work/i48.png" "$web/favicon.ico"

# The manifest's icons are the mark, with its rounded corners.
svg "$brand/galley-mark.svg" 192 m192 "$web/icons/Icon-192.png"
svg "$brand/galley-mark.svg" 512 m512 "$web/icons/Icon-512.png"

# A maskable icon is cut to whatever shape the platform likes, down to a circle 80% of its
# width (the W3C manifest's safe zone). So it is full-bleed ink, with the mark's tile drawn at
# 75%: then the proof and its mark, which reach 31 of 64 units from the centre, stay at 23.
# iOS rounds the corners of an apple-touch-icon itself and fills transparent corners with
# black, so it is drawn the same way.
bleed() {
  rsvg-convert -w "$(($1 * 3 / 4))" -h "$(($1 * 3 / 4))" "$brand/galley-mark.svg" -o "$work/b$1.png"
  magick -size "$1x$1" "xc:$ink" "$work/b$1.png" -gravity center -composite "$work/bleed$1.png"
  png "$work/bleed$1.png" "$2"
}
bleed 192 "$web/icons/Icon-maskable-192.png"
bleed 512 "$web/icons/Icon-maskable-512.png"
bleed 180 "$web/icons/apple-touch-icon.png"

echo "Rendered Galley's icons into ${web#"$root"/}."
