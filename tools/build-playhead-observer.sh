#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
frameworks="${FCP_APP:-/Applications/Final Cut Pro Creator Studio.app}/Contents/Frameworks"
root="outputs/VSR Playhead.app/Contents"
ext="$root/PlugIns/VSR Playhead.appex/Contents"
mkdir -p "$root/MacOS" "$ext/MacOS"
python3 - "$root" "$ext" <<'PY'
from pathlib import Path
import plistlib,sys
root, ext = map(Path,sys.argv[1:])
bundle = dict(CFBundleExecutable='Playhead', CFBundleName='VSR Playhead', CFBundleDisplayName='VSR Playhead',
              CFBundleIdentifier='local.vsr.playhead', CFBundlePackageType='APPL',
              CFBundleVersion='2', CFBundleShortVersionString='1.1')
(root/'Info.plist').write_bytes(plistlib.dumps(dict(bundle,LSUIElement=True)))
bundle.update(CFBundlePackageType='XPC!',CFBundleIdentifier='local.vsr.playhead.observer',
              NSExtension=dict(NSExtensionPointIdentifier='com.apple.FinalCut.WorkflowExtension',
                               ProExtensionPrincipalViewControllerClass='VSRPlayheadObserver',
                               ProExtensionAttributes=dict(ContentViewMinimumWidth=305,ContentViewMinimumHeight=130)))
(ext/'Info.plist').write_bytes(plistlib.dumps(bundle))
PY
swiftc QualityMonitor/Observer/Launcher.swift -o "$root/MacOS/Playhead"
clang -fobjc-arc -fmodules -O2 -F "$frameworks" -framework ProExtension -framework AppKit -framework CoreMedia \
    -Wl,-rpath,"$frameworks" -Wl,-e,_NSExtensionMain -fapplication-extension \
    QualityMonitor/Observer/Observer.m -o "$ext/MacOS/Playhead"
codesign --force --sign - --entitlements QualityMonitor/Observer/Sandbox.plist "${ext%/Contents}"
codesign --force --sign - "${root%/Contents}"
codesign --verify --deep --strict "${root%/Contents}"
python3 tests/check_playhead_bundle.py "${root%/Contents}"
