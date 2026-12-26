"""Check packaged metadata after the device binary checks in build.sh."""
import plistlib
import sys
import zipfile


def require(ok, detail):
    if not ok:
        raise ValueError(detail)


def verify(archive):
    main = "Payload/Anxin.app/"
    widget = main + "PlugIns/AnxinWidget.appex/"
    names = archive.namelist()
    require(len(names) == len(set(names)), "Duplicate ZIP entries")
    for path in names:
        require("_CodeSignature" not in path.split("/") and not path.endswith(".mobileprovision"),
                f"Signing material in unsigned bundle: {path}")
    bundles = []
    for folder, name, kind in [(main, "Anxin", "APPL"), (widget, "AnxinWidget", "XPC!")]:
        info = plistlib.loads(archive.read(folder + "Info.plist"))
        require(info["CFBundleExecutable"] == name and archive.getinfo(folder + name).file_size > 0, name)
        require(info["CFBundlePackageType"] == kind, "Unexpected bundle type")
        require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"], "Device bundle required")
        bundles.append(info)
    app, extension = bundles
    require(extension["CFBundleIdentifier"].startswith(app["CFBundleIdentifier"] + "."), "Extension identifier")
    for key in ["CFBundleVersion", "CFBundleShortVersionString"]:
        require(app[key] == extension[key], f"Extension mismatch: {key}")
    require(extension["NSExtension"]["NSExtensionPointIdentifier"] == "com.apple.widgetkit-extension",
            "Missing WidgetKit extension")
    require(app.get("NSSupportsLiveActivities") is True, "Missing Live Activities flag")
    require(app.get("NSHealthShareUsageDescription") and app.get("NSFaceIDUsageDescription"), "Permission text")
    plistlib.loads(archive.read(main + "PrivacyInfo.xcprivacy"))


if __name__ == "__main__":
    with zipfile.ZipFile(sys.argv[1]) as package:
        verify(package)
    print("Packaged iPhone app and WidgetKit metadata verified")
