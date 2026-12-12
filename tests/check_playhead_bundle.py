"""Verify the observer can be discovered outside Final Cut's own app bundle."""
import plistlib
import sys
from pathlib import Path

root = Path(sys.argv[1]) / "Contents"
app = plistlib.loads((root / "Info.plist").read_bytes())
extension, = (root / "PlugIns").glob("*.appex")
info = plistlib.loads((extension / "Contents/Info.plist").read_bytes())
assert info["CFBundleIdentifier"].startswith(app["CFBundleIdentifier"] + ".")
settings = info["NSExtension"]
assert settings["NSExtensionPointIdentifier"] == "com.apple.FinalCut.WorkflowExtension"
assert not settings.get("Dedicated"), "Dedicated blocks discovery outside the host bundle"
assert settings["ProExtensionPrincipalViewControllerClass"] == "VSRPlayheadObserver"
