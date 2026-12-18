#!/bin/sh
# Builds the landscape scene page used inside the iPhone and iPad app (one classic script, no modules).
# Run from weather-frog/web after changing anything under js/ that the scene uses. Needs Node (npx esbuild).
set -e
OUT=../WeatherFrog/Animals
npx --yes esbuild js/ios-scene.js --bundle --format=iife --target=safari16 --outfile="$OUT/scene.bundle.js"
cp ios-scene.html "$OUT/scene.html"
echo "wrote $OUT/scene.html and scene.bundle.js"
