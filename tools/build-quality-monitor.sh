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
           CFBundlePackageType='APPL', CFBundleVersion='4', CFBundleShortVersionString='1.3')
(root/'Info.plist').write_bytes(plistlib.dumps(app))
info = plistlib.loads(Path('Plugin/Info.plist').read_bytes())
info.update(app)
info.update(CFBundleDisplayName=name, CFBundleIdentifier=identifier+'.effect', CFBundlePackageType='XPC!',
            ProPlugPlugInGroupList=[dict(groupName='VSR Diagnostics', uuid=group)],
            ProPlugPlugInList=[dict(className='VSRQualityMonitor', displayName=name, group=group,
                                    infoString='Playhead callback bypass experiment', protocolNames=['FxFilter'],
                                    uuid=uuid, version='1.0')])
(xpc/'Info.plist').write_bytes(plistlib.dumps(info))

scene = ET.parse('Plugin/VSR Temporal (Debug).moef').getroot()
publish = scene.find('.//publishSettings')
for target in publish.findall('target'):
    publish.remove(target)
effect = scene.find('.//filter')
effect.attrib.update(name=name, pluginName=name, pluginUUID=uuid)
for parameter in effect.findall('parameter'):
    if int(parameter.get('id')) < 10000 or parameter.get('name') == '发布 OSC':
        effect.remove(parameter)
Path('outputs', name+'.moef').write_bytes(b'<?xml version="1.0" encoding="UTF-8"?>\n<!DOCTYPE ozxmlscene>\n' + ET.tostring(scene, encoding='utf-8'))
PY
swiftc QualityMonitor/Wrapper/Wrapper.swift -o "$root/MacOS/QualityMonitor"
swiftc -O -F /Library/Developer/SDKs/FxPlug.sdk/Library/Frameworks -import-objc-header QualityMonitor/Bridge.h Plugin/FramePlan.swift QualityMonitor/*.swift \
    -framework FxPlug -framework PluginManager -Xlinker -rpath -Xlinker '@loader_path/../Frameworks' -o "$xpc/MacOS/QualityMonitor"
for framework in FxPlug PluginManager; do
    ditto "/Library/Developer/Frameworks/$framework.framework" "$xpc/Frameworks/$framework.framework"
    codesign --force --sign - "$xpc/Frameworks/$framework.framework"
done
codesign --force --sign - "$plugin"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
