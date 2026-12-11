#!/bin/sh
# Core/build.sh <folder> [target]: ProofCore for the Mac apps' swiftc builds (Proof's and Papers' build.sh), into
# <folder>: libProofCore.a (the Swift and TeX Live's SyncTeX parser) and ProofCore.swiftmodule. A build links it with
#   -I <folder> -I Core/Sources/SyncTeXParser/include -L <folder> -lProofCore -lz
# Made by core-library.sh, which says when it is built again and where its words to translate go.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
# the nearest core-library.sh above: mac/'s in Capsule, Sources/' in a public export
S=$HERE; until [ -f "$S/core-library.sh" ] || [ "$S" = / ]; do S=$(dirname "$S"); done
OUT=${1:?Core/build.sh <folder> [target]}; TARGET=${2:-arm64-apple-macosx26.0}
exec sh "$S/core-library.sh" "$OUT" "$TARGET" ProofCore "$HERE" c SyncTeXParser
