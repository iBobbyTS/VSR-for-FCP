#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="outputs/VSR Quality Monitor.app"
root="$app/Contents"
plugin="$root/PlugIns/QualityMonitor.pluginkit"
xpc="$plugin/Contents"
mkdir -p "$root/MacOS" "$xpc"/{MacOS,Frameworks}
python3 - "$root" "$xpc" <<'PY'
from pathlib import Path
import plistlib, sys
import xml.etree.ElementTree as ET

root, xpc = map(Path, sys.argv[1:])
name = 'VSR Quality Monitor'
identifier = 'local.vsr.quality'
uuid = '322338D3-C2F2-448E-A55B-EFA595A172A7'
group = '1A6E5E44-9315-48DE-A845-1E43D5EDF4DD'
app = dict(CFBundleExecutable='QualityMonitor', CFBundleName=name, CFBundleIdentifier=identifier,
           CFBundlePackageType='APPL', CFBundleVersion='6', CFBundleShortVersionString='1.5')
(root/'Info.plist').write_bytes(plistlib.dumps(app))
info = plistlib.loads(Path('Plugin/Info.plist').read_bytes())
osc = info['ProPlugPlugInList'][1]
osc.update(group=group, uuid='9EEFC197-4544-4C6D-8F68-98CB0C173B98', supportedPlugins=[uuid],
           displayName='VSR Quality Selection')
info.update(app)
info.update(CFBundleDisplayName=name, CFBundleIdentifier=identifier+'.effect', CFBundlePackageType='XPC!',
            ProPlugPlugInGroupList=[dict(groupName='VSR Diagnostics', uuid=group)],
            ProPlugPlugInList=[dict(className='VSRQualityMonitor', displayName=name, group=group,
                                    infoString='Global bypass experiment', protocolNames=['FxFilter'],
                                    uuid=uuid, version='1.0'), osc])
(xpc/'Info.plist').write_bytes(plistlib.dumps(info))

source = Path('Plugin/VSR Temporal (Debug).moef').read_text()
source = ''.join(line for line in source.splitlines(keepends=True) if 'name="Mask Count"' not in line)
effect = ET.fromstring(source).find('.//filter')
# The monitor starts with its RENDER label visible. Preserve Motion's XML formatting.
preview, = (line for line in source.splitlines() if '<parameter name="Show frames" id="104"' in line)
source = source.replace(preview, preview.replace('default="1" value="1"', 'default="0" value="0"'))
Path('outputs', name+'.moef').write_text(source.replace(effect.get('pluginUUID'), uuid)
                                              .replace(effect.get('pluginName'), name))
PY
swiftc QualityMonitor/Wrapper/Wrapper.swift -o "$root/MacOS/QualityMonitor"
mkdir -p "$xpc/Resources"
xcrun -sdk macosx metal -o "$xpc/Resources/Selection.metallib" Plugin/Selection.metal
swiftc -O -D QUALITY_MONITOR -F /Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks -import-objc-header QualityMonitor/Bridge.h Plugin/*.swift QualityMonitor/QualityLabel.swift \
    -framework FxPlug -framework PluginManager -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' -o "$xpc/MacOS/QualityMonitor"
for framework in FxPlug PluginManager; do
    ditto "/Library/Developer/Frameworks/$framework.framework" "$xpc/Frameworks/$framework.framework"
    codesign --force --sign - "$xpc/Frameworks/$framework.framework"
done
codesign --force --sign - "$plugin"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
