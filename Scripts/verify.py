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
