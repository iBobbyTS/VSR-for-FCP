"""Check the published controls against the installed FxPlug and its OSC."""
import plistlib
import sys
import xml.etree.ElementTree as ET
from pathlib import Path

template, plugin = map(Path, sys.argv[1:])
root = ET.parse(template)
effect, = root.findall(".//filter")
info = plistlib.loads((plugin / "Contents/Info.plist").read_bytes())
fx, osc = info["ProPlugPlugInList"]
assert effect.get("pluginUUID") == fx["uuid"] and fx["displayName"] == template.stem
assert osc["supportedPlugins"] == [fx["uuid"]]
assert (plugin / "Contents/Resources/Selection.metallib").is_file()
publish = root.find(".//publishSettings")
assert publish.findtext("version") == "2"
assert [(t.get("object"), t.get("channel"), t.get("name")) for t in publish.findall("target")] == [
    (effect.get("id"), "./" + str(i), name) for i, name in
    [(105, "Toggle Global Bypass"), (100, "Left"), (101, "Right"),
     (102, "Bottom"), (103, "Top"), (104, "Show frames")]]
assert effect.find("parameter[@id='10005']").get("value") == "1"
assert effect.find("parameter[@id='105']") is None
preview = effect.find("parameter[@id='104']")
expected = "0" if fx["className"] == "VSRQualityMonitor" else "1"
assert preview.get("default") == preview.get("value") == expected
print(template.stem, "published controls and OSC verified")
