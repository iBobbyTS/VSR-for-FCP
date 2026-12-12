#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
model=${1:?Pass path to exported STTNAuto.mlpackage}
app="outputs/VSR (Debug).app"
root="$app/Contents"
plugin="$root/PlugIns/VSR.pluginkit"
xpc="$plugin/Contents"
mkdir -p "$root/MacOS" "$xpc"/{MacOS,Resources,Frameworks}
cat > "$root/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>VSR</string>
<key>CFBundleName</key><string>VSR (Debug)</string>
<key>CFBundleIdentifier</key><string>local.vsr.debug</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
</dict></plist>
EOF
swiftc tools/Wrapper.swift -o "$root/MacOS/VSR"
cp Plugin/Info.plist "$xpc/"
swiftc -O -F /Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks -import-objc-header Plugin/Bridge.h Plugin/*.swift \
    -framework FxPlug -framework PluginManager -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' -o "$xpc/MacOS/VSR"
xcrun -sdk macosx metal -o "$xpc/Resources/Selection.metallib" Plugin/Selection.metal
xcrun coremlcompiler compile "$model" "$xpc/Resources"
for framework in FxPlug PluginManager; do
    ditto "/Library/Developer/Frameworks/$framework.framework" "$xpc/Frameworks/$framework.framework"
    codesign --force --sign - "$xpc/Frameworks/$framework.framework"
done
codesign --force --sign - "$plugin"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
cp 'Plugin/VSR Temporal (Debug).moef' outputs/
