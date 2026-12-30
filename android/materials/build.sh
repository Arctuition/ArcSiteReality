#!/bin/sh
# Compiles the materials. matc must be the same version as the Filament library in
# ../build.gradle.kts (1.75.1), or the app rejects the output at run time.
# Usage: MATC=/path/to/filament/bin/matc ./build.sh
set -e
cd "$(dirname "$0")"
for f in *.mat; do
    "${MATC:?set MATC to matc 1.75.1}" -p mobile -a opengl -o "../src/main/assets/arcsite_reality/materials/${f%.mat}.filamat" "$f"
done
