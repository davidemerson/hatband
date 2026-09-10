#!/bin/sh
# Regenerates spec/vectors/cards.json. Run on Linux: Ed25519 signatures are
# deterministic there, so the file only changes when the format does.
#
# Writes through a temporary file. Redirecting straight at the target truncates
# it before swift run starts, so a compile error would leave the contract
# between Packages/HatbandCore and site/ empty on disk.
set -eu
cd "$(dirname "$0")/.."

out=spec/vectors/cards.json
tmp=$(mktemp "${TMPDIR:-/tmp}/vectors.XXXXXX")
trap 'rm -f "$tmp"' EXIT INT TERM HUP

swift run --package-path Packages/HatbandCore -c release hatband-vectors > "$tmp"
[ -s "$tmp" ] || { echo "the generator wrote nothing; $out is untouched" >&2; exit 1; }
mv "$tmp" "$out"
echo "wrote $out ($(wc -c < "$out") bytes)"
