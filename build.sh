#!/bin/sh
# Builds fpcReader into build/. Epubunum's lib/ comes from the submodule
# external/Epubunum (git submodule update --init), else from beside this
# repository (../Epubunum), unless EPUBUNUM names it:
#   EPUBUNUM=/path/to/Epubunum ./build.sh
set -e
cd "$(dirname "$0")"
if [ -z "$EPUBUNUM" ]; then
  for d in external/Epubunum ../Epubunum ../epubunum; do
    if [ -f "$d/lib/Epub.Book.pas" ]; then EPUBUNUM=$d; break; fi
  done
fi
if [ ! -f "$EPUBUNUM/lib/Epub.Book.pas" ]; then
  echo "Epubunum not found: git submodule update --init" >&2
  echo "(or EPUBUNUM=/path/to/Epubunum ./build.sh)" >&2
  exit 1
fi
mkdir -p build
fpc -O2 -Fu"$EPUBUNUM/lib" -Fi"$EPUBUNUM/lib" -Fusrc -FUbuild -FEbuild src/fpcReader.lpr
