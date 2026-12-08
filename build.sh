#!/bin/sh
# Builds fpcReader into build/. Epubunum's lib/ is looked for beside this
# repository (../Epubunum or ../epubunum) unless EPUBUNUM names it:
#   EPUBUNUM=/path/to/Epubunum ./build.sh
set -e
cd "$(dirname "$0")"
if [ -z "$EPUBUNUM" ]; then
  for d in ../Epubunum ../epubunum; do
    if [ -f "$d/lib/Epub.Book.pas" ]; then EPUBUNUM=$d; break; fi
  done
fi
if [ ! -f "$EPUBUNUM/lib/Epub.Book.pas" ]; then
  echo "Epubunum not found beside this folder: git clone https://github.com/WhisperBooks/Epubunum.git .." >&2
  echo "(or EPUBUNUM=/path/to/Epubunum ./build.sh)" >&2
  exit 1
fi
mkdir -p build
fpc -O2 -Fu"$EPUBUNUM/lib" -Fi"$EPUBUNUM/lib" -Fusrc -FUbuild -FEbuild src/fpcReader.lpr
