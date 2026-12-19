#!/usr/bin/env bash
# Puts the species model files into the app's resource folder, or stops the build.
#
#   fetch_model.sh SOURCE SHA256 [DEST_DIR]
#
#   SOURCE    the model archive (species-model.tar, made by the "Species ID conversion" workflow):
#             an https address (a GitHub Release asset), or a path to a local file (for example one restored
#             from the Actions cache by an earlier workflow step).
#   SHA256    the archive's SHA-256, pinned in the workflow (64 hex digits). Any other content is refused.
#   DEST_DIR  default CameraTransfer/Resources/Models/Species (git-ignored)
#
# Used by CI at BUILD time only. The app itself never downloads anything: the files end up inside the app
# bundle. If the archive does not match the hash, nothing is extracted, DEST_DIR is left without model files
# and the script exits 1 (the build fails). Running it again with the same hash is a no-op.
# The app also builds and runs without these files: the feature is then simply off.
set -euo pipefail

if [ "$#" -lt 2 ] || [ "$#" -gt 3 ]; then
  sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'
  exit 2
fi
SOURCE="$1"
WANT="$(printf '%s' "$2" | tr 'A-F' 'a-f')"
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
DEST="${3:-$ROOT/CameraTransfer/Resources/Models/Species}"
STATE="$ROOT/.species-model-state"   # records which archive DEST holds (git-ignored, outside the bundle)

if ! printf '%s' "$WANT" | grep -Eq '^[0-9a-f]{64}$'; then
  echo "fetch_model: the second argument must be a 64-digit SHA-256" >&2
  exit 2
fi

sha256_of() {
  if command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1; else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

if [ -f "$STATE" ] && [ "$(cat "$STATE")" = "$WANT" ] && [ -f "$DEST/species_model.pack" ]; then
  echo "fetch_model: $DEST already holds archive ${WANT:0:12}...; nothing to do"
  exit 0
fi

WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
ARCHIVE="$WORK/species-model.tar"
case "$SOURCE" in
  https://*) curl --fail --location --silent --show-error --retry 3 --retry-delay 5 --output "$ARCHIVE" "$SOURCE" ;;
  http://*)  echo "fetch_model: plain http is refused" >&2; exit 2 ;;
  *)         cp "$SOURCE" "$ARCHIVE" ;;
esac

GOT="$(sha256_of "$ARCHIVE")"
if [ "$GOT" != "$WANT" ]; then
  echo "fetch_model: HASH MISMATCH. expected $WANT, got $GOT. The model is NOT installed." >&2
  exit 1
fi

# Only plain file names are allowed in the archive (no paths, no links).
if tar -tf "$ARCHIVE" | grep -Eq '(^/|\.\./|/)'; then
  echo "fetch_model: the archive contains paths; refusing it" >&2
  exit 1
fi
rm -rf "$DEST"
mkdir -p "$DEST"
tar -xf "$ARCHIVE" -C "$DEST"
for f in species_model.pack species_meta.json species_animals_labels.tsv species_animals_embeddings.i8 \
         species_plants_labels.tsv species_plants_embeddings.i8; do
  [ -f "$DEST/$f" ] || { echo "fetch_model: $f is missing from the archive" >&2; rm -rf "$DEST"; exit 1; }
done
printf '%s' "$WANT" > "$STATE"
echo "fetch_model: installed archive ${WANT:0:12}... into $DEST"
ls -l "$DEST" | tail -n +2
