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
extra = []
if fx["className"] == "VSRTemporalEffect":
    extra = [(108, "Mask Count")]
    count = effect.find("parameter[@id='108']")
    assert count.get("default") == count.get("value") == "1"
    assert fx["uuid"] == "D25E9CAA-D92A-41DA-A377-EFDA8F5B1E03"
    assert effect.get("pluginVersion") == "1"
assert [(t.get("object"), t.get("channel"), t.get("name")) for t in publish.findall("target")] == [
    (effect.get("id"), "./" + str(i), name) for i, name in
    [(105, "Toggle Global Bypass"), (100, "Left"), (101, "Right"),
     (102, "Bottom"), (103, "Top"), (104, "Show frames")] + extra]
assert effect.find("parameter[@id='10005']").get("value") == "1"
assert effect.find("parameter[@id='105']") is None
preview = effect.find("parameter[@id='104']")
expected = "0" if fx["className"] == "VSRQualityMonitor" else "1"
assert preview.get("default") == preview.get("value") == expected
print(template.stem, "published controls and OSC verified")
