"""Offline FamilyGuard checks. --app and --signed need only the standard library."""
import argparse
import plistlib
from pathlib import Path
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
APP = "FamilyGuard"
GROUP = "com.apple.security.application-groups"
FAMILY = "com.apple.developer.family-controls"
CONTAINERS = "com.apple.developer.icloud-container-identifiers"
SERVICES = "com.apple.developer.icloud-services"
# Target -> (extension point, principal class or SwiftUI entry point).
EXTENSIONS = {
    "DeviceActivityMonitorExtension": ("com.apple.deviceactivity.monitor-extension", "FamilyGuardMonitor"),
    "ShieldActionExtension": ("com.apple.ManagedSettings.shield-action-service", "FamilyGuardShieldAction"),
    "ShieldConfigurationExtension": ("com.apple.ManagedSettingsUI.shield-configuration-service", "FamilyGuardShieldConfiguration"),
    "DeviceActivityReportExtension": ("com.apple.deviceactivityui.report-extension", None),
}


def require(ok, reason):
    if not ok:
        raise ValueError(reason)


def app_info(info):
    require(info.get("CKSharingSupported") is True, "CloudKit sharing not declared")
    require("remote-notification" in info.get("UIBackgroundModes", []), "Background push mode missing")
    require(info.get("NSFaceIDUsageDescription", "").strip(), "Face ID purpose missing")
    require(info.get("CFBundleDisplayName") == APP, "Unexpected app display name")


def extension_info(name, info, compiled):
    point, principal = EXTENSIONS[name]
    if principal:
        settings = info.get("NSExtension", {})
        module = name if compiled else "$(PRODUCT_MODULE_NAME)"
        require(settings.get("NSExtensionPointIdentifier") == point, f"{name}: wrong extension point")
        require(settings.get("NSExtensionPrincipalClass") == f"{module}.{principal}", f"{name}: wrong class")
    else:
        require(info.get("EXAppExtensionAttributes", {}).get("EXExtensionPointIdentifier") == point,
                f"{name}: wrong ExtensionKit point")


def permissions(name, ent, group, cloud):
    require(ent.get(FAMILY) is True, f"{name}: Family Controls missing")
    require(group in ent.get(GROUP, []), f"{name}: App Group mismatch")
    if name == APP:
        require(cloud in ent.get(CONTAINERS, []), "CloudKit container mismatch")
        require("CloudKit" in ent.get(SERVICES, []), "CloudKit service missing")
        require(ent.get("aps-environment") in ("development", "production"), "APNs entitlement missing")


def source(project):
    targets = project["targets"]
    app = targets[APP]
    require(app["type"] == "application" and app["platform"] == "iOS", "Invalid app target")
    app_info(app["info"]["properties"])
    require({d["target"] for d in app["dependencies"] if d.get("embed")} == set(EXTENSIONS),
            "All four Screen Time extensions must be embedded")
    base = app["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"]
    require(base and "$" not in base, "Expected a concrete app bundle ID")
    ent = plistlib.loads((ROOT / app["settings"]["base"]["CODE_SIGN_ENTITLEMENTS"]).read_bytes())
    group, cloud = ent[GROUP][0], ent[CONTAINERS][0]
    require(group.startswith("group.") and cloud.startswith("iCloud."), "Invalid container names")
    for path, literal in [
        ("FamilyGuard/Utilities/Constants.swift", f'appGroupID = "{group}"'),
        ("ShieldActionExtension/FamilyGuardShieldAction.swift", f'suiteName: "{group}"'),
        ("FamilyGuard/FamilyLink/LinkCloud.swift", f'identifier = "{cloud}"'),
        ("FamilyGuard/Views/Parent/StatisticsView.swift", 'DeviceActivityReport(.init("totalActivity")'),
        ("DeviceActivityReportExtension/FamilyGuardReportExtension.swift", 'Self("totalActivity")'),
    ]:
        require(literal in (ROOT / path).read_text(encoding="utf-8"), f"{path}: shared identifier mismatch")
    identifiers = {base}
    permissions(APP, ent, group, cloud)
    for name, (_, principal) in EXTENSIONS.items():
        target = targets[name]
        expected = "app-extension" if principal else "extensionkit-extension"
        require(target["platform"] == "iOS" and target["type"] == expected, f"{name}: wrong target type")
        build = target["settings"]["base"]
        identifier = build["PRODUCT_BUNDLE_IDENTIFIER"]
        require(identifier.startswith(base + ".") and identifier not in identifiers, f"{name}: invalid bundle ID")
        identifiers.add(identifier)
        permissions(name, plistlib.loads((ROOT / build["CODE_SIGN_ENTITLEMENTS"]).read_bytes()), group, cloud)
        info = plistlib.loads((ROOT / build["INFOPLIST_FILE"]).read_bytes())
        require(info["CFBundleIdentifier"] == "$(PRODUCT_BUNDLE_IDENTIFIER)", f"{name}: static ID")
        extension_info(name, info, False)
        swift = "\n".join(p.read_text(encoding="utf-8") for p in (ROOT / name).glob("*.swift"))
        entry = f"class {principal}:" if principal else "@main\nstruct FamilyGuardReportExtension:"
        require(entry in swift, f"{name}: entry point missing")
    monitor = {s["path"] for s in targets["DeviceActivityMonitorExtension"]["sources"]}
    for path in ("Services/RestrictionPolicy", "Models/AppLimit", "Models/BlockSchedule", "Utilities/Constants"):
        require(f"FamilyGuard/{path}.swift" in monitor, f"Monitor missing shared source {path}")
    return group, cloud


def signing(path, name, bundle_id, team):
    subprocess.run(["codesign", "--verify", "--strict", str(path)], check=True)
    data = subprocess.check_output(["codesign", "-d", "--entitlements", ":-", str(path)])
    ent = plistlib.loads(data)
    owner = ent.get("com.apple.developer.team-identifier")
    require(owner and (team is None or team == owner), f"{name}: signing team mismatch")
    require(ent.get("application-identifier", "").split(".", 1)[-1] == bundle_id, f"{name}: signed ID mismatch")
    group = plistlib.loads((ROOT / APP / "FamilyGuard.entitlements").read_bytes())
    permissions(name, ent, group[GROUP][0], group[CONTAINERS][0])
    return owner


def bundle(path, signed=False):
    paths = {APP: path}
    for name, (_, principal) in EXTENSIONS.items():
        paths[name] = path / ("PlugIns" if principal else "Extensions") / (name + ".appex")
    ids = set()
    team = None
    for name, directory in paths.items():
        require(directory.is_dir(), f"{name}: missing bundle")
        info = plistlib.loads((directory / "Info.plist").read_bytes())
        identifier = info["CFBundleIdentifier"]
        require(identifier and "$" not in identifier and identifier not in ids, f"{name}: invalid compiled ID")
        ids.add(identifier)
        require((directory / info["CFBundleExecutable"]).is_file(), f"{name}: missing executable")
        version = (info["CFBundleVersion"], info["CFBundleShortVersionString"])
        if name == APP:
            app_info(info)
            base, app_version = identifier, version
        else:
            require(identifier.startswith(base + "."), f"{name}: ID outside app namespace")
            require(version == app_version, f"{name}: version mismatch")
            extension_info(name, info, True)
        if signed:
            team = signing(directory, name, identifier, team)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path)
    parser.add_argument("--signed", action="store_true", help="Also verify signatures and signed entitlements on macOS")
    args = parser.parse_args()
    if args.app:
        bundle(args.app, args.signed)
        print("PASS packaged app and four extensions" + (" including signed entitlements" if args.signed else " (signatures not checked)"))
    else:
        if args.signed:
            parser.error("--signed requires --app")
        import yaml
        source(yaml.safe_load((ROOT / "project.yml").read_bytes()))
        print("PASS project, five targets, extension wiring, App Group, Family Controls, CloudKit and APNs declarations")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, KeyError, IndexError, plistlib.InvalidFileException, subprocess.CalledProcessError) as error:
        sys.exit(f"Preflight failed: {error}")
