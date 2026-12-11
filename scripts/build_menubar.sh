#!/bin/bash
# Builds dist/MacCleanerBar.app with the Command Line Tools. No Xcode needed.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP="$ROOT/dist/MacCleanerBar.app"
BINARY="$APP/Contents/MacOS/MacCleanerBar"
SOURCES=("$ROOT"/Sources/MacCleanerBar/*.swift)

cd "$ROOT"

# A running copy keeps the old binary in memory and stays in the menu bar, so
# the user would keep seeing the previous version. Close it before building.
echo "==> Copias abiertas"
running="$(pgrep -x MacCleanerBar || true)"
pids() { echo "$1" | tr '\n' ' ' | sed 's/ *$//'; }
if [ -n "$running" ]; then
    echo "    Cierro MacCleanerBar (pid: $(pids "$running")) antes de compilar."
    echo "    Si no la cierro, la barra seguiría mostrando la versión anterior."
    kill $running 2>/dev/null || true
    for _ in 1 2 3 4 5 6 7 8 9 10; do
        pgrep -x MacCleanerBar >/dev/null || break
        sleep 0.3
    done
    left="$(pgrep -x MacCleanerBar || true)"
    if [ -n "$left" ]; then
        echo "    No cerró sola. La cierro a la fuerza (pid: $(pids "$left"))."
        kill -9 $left 2>/dev/null || true
        sleep 0.5
    fi
    echo "    Cerrada. Ábrela otra vez al terminar la compilación."
else
    echo "    Ninguna."
fi

echo "==> Compilando"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc \
    -swift-version 5 \
    -O \
    -whole-module-optimization \
    "${SOURCES[@]}" \
    -o "$BINARY"

cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
[ -f "$ROOT/Resources/AppIcon.icns" ] && cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
for lproj in "$ROOT"/Resources/*.lproj; do
    [ -d "$lproj" ] || continue
    cp -R "$lproj" "$APP/Contents/Resources/"
done

# A stable identity keeps the Full Disk Access grant across rebuilds.
# Create one with scripts/make_signing_cert.sh, then export CODESIGN_IDENTITY.
IDENTITY="${CODESIGN_IDENTITY:-}"
if [ -z "$IDENTITY" ]; then
    IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null \
        | sed -n 's/.*"\(MacCleanerBar Dev[^"]*\)".*/\1/p' | head -1)"
fi

echo "==> Firmando"
if [ -n "$IDENTITY" ]; then
    codesign --force --options runtime --sign "$IDENTITY" "$APP"
    echo "    Firma: $IDENTITY"
else
    codesign --force --sign - "$APP"
    echo "    Firma ad-hoc. El permiso Acceso Total al Disco se pierde en cada compilación."
    echo "    Ejecuta scripts/make_signing_cert.sh y vuelve a compilar para evitarlo."
fi

echo "==> Listo: $APP"
echo "    Ábrela con: open \"$APP\""
