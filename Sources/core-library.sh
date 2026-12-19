#!/bin/sh
# core-library.sh <folder> <target> <module> <package> [c <C target>]... [on <package>]...: a Swift package of a core
# (Proof's, Papers', Notes', the common rules) built with swiftc, and clang for its C targets, into <folder> as
# lib<module>.a and <module>.swiftmodule, for the Mac apps' swiftc builds and the checks. Each package's build.sh calls it
# with its module, its C targets (Sources/<C target>, its headers in include/) and the packages it sits on, which are
# built first into the same folder by their own build.sh.
# Built again only when a file or folder of the package (a folder is newer once a file in it is added, removed or
# renamed), this script or a library it sits on is newer than its library; always
# optimised. CORE_STRINGS=<folder> also writes the words to translate there, as swiftc's .stringsdata; a package it sits
# on writes its own beside it, in a folder named for that package's module.
# Any path may hold a space: the sources are named from inside the package, and every list is built with set --.
set -e
OUT=$1; TARGET=$2; MODULE=$3; PKG=$4; shift 4
SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
mkdir -p "$OUT"; OUT="$(cd "$OUT" && pwd)"
case "$CORE_STRINGS" in ""|/*) ;; *) CORE_STRINGS="$PWD/$CORE_STRINGS" ;; esac
LIB="$OUT/lib$MODULE.a"
C=; STALE=
[ -f "$LIB" ] || STALE=1
while [ $# -gt 0 ]; do
  case "$1" in
    c) C="$C $2" ;;
    on)
      m=$(sed -n 's/^ *name: "\([^"]*\)".*/\1/p' "$2/Package.swift" | head -1)
      CORE_STRINGS=${CORE_STRINGS:+$(dirname "$CORE_STRINGS")/$m} sh "$2/build.sh" "$OUT" "$TARGET"
      if [ "$OUT/lib$m.a" -nt "$LIB" ]; then STALE=1; fi ;;
    *) echo "core-library.sh: c or on, not $1" >&2; exit 2 ;;
  esac
  shift 2
done
cd "$PKG"
if [ -z "$STALE" ] && { [ -z "$CORE_STRINGS" ] || [ -d "$CORE_STRINGS" ]; } &&
   [ -z "$(find Sources build.sh "$SELF" -newer "$LIB" | head -1)" ]; then exit 0; fi
command -v swiftc >/dev/null || { echo "swiftc is missing: xcode-select --install" >&2; exit 1; }
# made apart and moved in, so a build reading the folder meanwhile never finds half a library
T=$(mktemp -d "$OUT/.making.XXXXXX"); trap 'rm -rf "$T"' EXIT
set --
for c in $C; do
  set -- "$@" -I "Sources/$c/include"
  for f in "Sources/$c"/*.c; do
    clang -c -O2 -w -target "$TARGET" -I "Sources/$c/include" -o "$T/$c-$(basename "$f" .c).o" "$f"
  done
done
if [ -n "$CORE_STRINGS" ]; then
  rm -rf "$CORE_STRINGS"; mkdir -p "$CORE_STRINGS"
  set -- "$@" -emit-localized-strings -emit-localized-strings-path "$CORE_STRINGS"
fi
find "Sources/$MODULE" -name '*.swift' > "$T/sources"
while IFS= read -r f; do set -- "$@" "$f"; done < "$T/sources"
swiftc -O -parse-as-library -diagnostic-style llvm -target "$TARGET" -module-name "$MODULE" -I "$OUT" \
  -emit-module -emit-module-path "$T/$MODULE.swiftmodule" -emit-library -static -o "$T/swift.a" "$@"
if [ -n "$C" ]; then libtool -static -o "$T/lib$MODULE.a" "$T/swift.a" "$T"/*.o 2>/dev/null; else mv "$T/swift.a" "$T/lib$MODULE.a"; fi
mv -f "$T/$MODULE".swift* "$OUT/"
mv -f "$T/lib$MODULE.a" "$LIB"
