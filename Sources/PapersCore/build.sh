#!/bin/sh
# build.sh <folder> [target]: PapersCore for the Mac apps' swiftc builds and the checks, into <folder>,
# with the common rules and the PDF reading it is built on (CommonRules' and CommonPDF's build.sh, into the same
# folder): libPapersCore.a and PapersCore.swiftmodule. A build links it with
#   -I <folder> -L <folder> -lPapersCore -lCommonRules -lCommonPDF
# Made by core-library.sh, which says when it is built again and where its words to translate go.
set -e
HERE="$(cd "$(dirname "$0")" && pwd)"
# the nearest core-library.sh above: mac/'s in Capsule, Sources/' in a public export
S=$HERE; until [ -f "$S/core-library.sh" ] || [ "$S" = / ]; do S=$(dirname "$S"); done
OUT=${1:?build.sh <folder> [target]}; TARGET=${2:-arm64-apple-macosx15.0}
exec sh "$S/core-library.sh" "$OUT" "$TARGET" PapersCore "$HERE" on "$HERE/../CommonRules" on "$HERE/../CommonPDF"
