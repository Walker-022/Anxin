"""Offline project checks, independent of Xcode."""
import json
import plistlib
import re
import struct
import xml.etree.ElementTree as ET
from pathlib import Path

root = Path(__file__).resolve().parents[1]
project = root / "Anxin.xcodeproj"
pbx = (project / "project.pbxproj").read_text()
scheme = ET.parse(project / "xcshareddata/xcschemes/Anxin.xcscheme")
for item in scheme.iter("BuildableReference"):
    assert item.attrib["BlueprintIdentifier"] in pbx
for directory in ["App", "Core", "Shared", "Widget", "Tests", "IntegrationTests", "UITests"]:
    for path in (root / directory).rglob("*.swift"):
        count = len(re.findall(r"/\* " + re.escape(path.name) + r" in Sources \*/ = ", pbx))
        assert count == (2 if directory == "Shared" else 1), path
for file in (root / "Config").iterdir():
    data = plistlib.loads(file.read_bytes())
    if file.name == "App.plist":
        assert data["NSSupportsLiveActivities"] and data["NSHealthShareUsageDescription"]
    if file.name == "Widget.plist":
        assert data["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension"
icons = root / "App/Assets.xcassets/AppIcon.appiconset"
icon = json.loads((icons / "Contents.json").read_text())["images"][0]
png = (icons / icon["filename"]).read_bytes()
assert struct.unpack(">IIBB", png[16:26]) == (1024, 1024, 8, 2)
assert "AnxinWidget.appex in Embed App Extensions" in pbx
print("Project references, scheme, property lists, icon and extension embedding OK")

from select_simulator import choose

accent = json.loads((icons.parent / "AccentColor.colorset/Contents.json").read_text())
assert len(accent["colors"]) == 2
device1 = "A1000000-BBBB-CCCC-DDDD-000000000001"
device2 = "A1000000-BBBB-CCCC-DDDD-000000000002"
destinations = [
    "{ platform:iOS Simulator, id:placeholder, name:Any iOS Simulator Device }",
    "{ platform:iOS Simulator, id:%s, OS:18.9, name:iPhone 16 }" % device1,
    "{ platform:iOS Simulator, arch:arm64, id:%s, OS:18.10, name:iPhone 16 Pro }" % device2,
    "{ platform:iOS Simulator, id:%s, OS:26.0, name:iPad Air }" % device1,
    "Ineligible destinations for the Anxin scheme:",
    "{ platform:iOS Simulator, id:%s, OS:26.0, name:iPhone 17 }" % device1,
]
assert choose(destinations) == device2
try:
    choose(destinations[3:])
except ValueError:
    pass
else:
    raise AssertionError("Accepted an ineligible device")
print("Accent colors and simulator selection OK")

app_info = plistlib.loads((root / "Config/App.plist").read_bytes())
assert app_info.get("LSSupportsOpeningDocumentsInPlace") is True
assert any(t.get("LSItemContentTypes") == ["public.json"] and t.get("CFBundleTypeRole") == "Viewer"
           for t in app_info["CFBundleDocumentTypes"])
assert not app_info.get("UIFileSharingEnabled")
print("JSON document handler OK")
