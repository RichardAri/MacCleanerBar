#!/bin/bash
# Compiles the app sources with the test runner and runs the checks.
# No SwiftPM: the Command Line Tools on this Mac cannot link a manifest.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

SOURCES=()
for file in "$ROOT"/Sources/MacCleanerBar/*.swift; do
    # main.swift has top-level code and its own entry point.
    [ "$(basename "$file")" = "main.swift" ] && continue
    SOURCES+=("$file")
done

cd "$ROOT"
echo "==> Compilando pruebas"
swiftc -swift-version 5 -o "$WORK/tests" "${SOURCES[@]}" "$ROOT/Tests/MacCleanerBarTests/TestRunner.swift"

echo "==> Ejecutando pruebas"
"$WORK/tests"
