#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/guard-host.sh

app="build/Planets Lab.app"
out=build/lab
mkdir -p "$app/Contents/MacOS" "$out"
cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>PlanetsLab</string>
<key>CFBundleIdentifier</key><string>dev.levelorbit.planets.lab</string>
<key>CFBundleName</key><string>Planets Lab</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
flags=(-target arm64-apple-macos26.0 -swift-version 6 -whole-module-optimization)
swiftc "${flags[@]}" -parse-as-library -module-name PlanetsCore -emit-module -emit-object Sources/PlanetsCore/*.swift -o "$out/PlanetsCore.o" -emit-module-path "$out/PlanetsCore.swiftmodule"
echo "module PlanetsPrivate { header \"$PWD/Sources/PlanetsPrivate/include/PlanetsPrivate.h\" export * }" > "$out/module.modulemap"
clang -target arm64-apple-macos26.0 -ISources/PlanetsPrivate/include -c Sources/PlanetsPrivate/PlanetsPrivate.c -o "$out/PlanetsPrivate.o"
sources=(Sources/Planets/**/*.swift)
swiftc "${flags[@]}" -D PLANETS_LAB -I "$out" "$out"/Planets{Private,Core}.o "${(@)sources:#Sources/Planets/main.swift}" Tools/Lab/*.swift -o "$app/Contents/MacOS/PlanetsLab"
codesign --force --sign - "$app"
case "${1:-}" in
  --build-only) ;;
  --check) exec "$app/Contents/MacOS/PlanetsLab" "$@" ;;
  "") open "$app" ;;
  *) print -u2 "usage: ./scripts/lab.sh [--build-only | --check [--full-screen]]"; exit 2 ;;
esac
