#!/bin/bash
# Builds eazyconverter.mcpb, the file that installs in the Claude app. Run it on a Mac with Xcode and Node.
set -euo pipefail
cd "$(dirname "$0")"
app=../eazyConverter
out=build/extension

npm ci --ignore-scripts
npm run check
npm run bundle

# The converter is the app's own readers and writers, with no screens and no speech.
sources=(helper/main.swift "$app"/Import/*.swift "$app"/Util/*.swift "$app"/Model/DocumentModel.swift
         "$app"/Export/DocxWriter.swift "$app"/Export/Exporters.swift "$app"/Export/PDFWriter.swift)
for arch in arm64 x86_64; do
  xcrun swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" -sdk "$(xcrun --sdk macosx --show-sdk-path)" \
    -module-name eazyconverter_helper -o "build/helper-$arch" "${sources[@]}"
done
helper="$out/server/eazyconverter-helper"
lipo -create build/helper-arm64 build/helper-x86_64 -output "$helper"
strip -x "$helper"
# Set MACOS_SIGNING_IDENTITY to a Developer ID to sign it properly. Without one it's signed for no one in particular.
codesign --force --options runtime --identifier com.lisanhasnain.eazyconverter.helper --sign "${MACOS_SIGNING_IDENTITY:--}" "$helper"

cp manifest.json ../LICENSE "$out/"
cp "$app"/Assets.xcassets/AppIcon.appiconset/mac-512.png "$out/icon.png"
npx --no-install mcpb validate "$out/manifest.json"
npx --no-install mcpb pack "$out" build/eazyconverter.mcpb
