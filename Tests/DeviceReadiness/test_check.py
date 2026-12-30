"""Use synthetic bundles and signing data only. Never alter a real app or profile."""
from pathlib import Path
import plistlib
import tempfile
import unittest
from unittest.mock import patch

import yaml
import check


class ReadinessTests(unittest.TestCase):
    def setUp(self):
        self.project = yaml.safe_load((check.ROOT / "project.yml").read_bytes())
        self.targets = self.project["targets"]

    def test_source(self):
        check.source(self.project)

    def test_missing_embed(self):
        self.targets[check.APP]["dependencies"].pop()
        with self.assertRaisesRegex(ValueError, "embedded"):
            check.source(self.project)

    def test_duplicate_id(self):
        names = list(check.EXTENSIONS)
        self.targets[names[1]]["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"] = (
            self.targets[names[0]]["settings"]["base"]["PRODUCT_BUNDLE_IDENTIFIER"])
        with self.assertRaisesRegex(ValueError, "bundle ID"):
            check.source(self.project)

    def test_group_and_permissions(self):
        group, cloud = check.source(self.project)
        ent = plistlib.loads((check.ROOT / "FamilyGuard/FamilyGuard.entitlements").read_bytes())
        for key in (check.FAMILY, check.GROUP, check.SERVICES, check.CONTAINERS, "aps-environment"):
            with self.subTest(key=key), self.assertRaises(ValueError):
                check.permissions(check.APP, {k: v for k, v in ent.items() if k != key}, group, cloud)

    def fixture(self, root):
        app = root / "FamilyGuard.app"
        for name in (check.APP, *check.EXTENSIONS):
            target = self.targets[name]
            build = target["settings"]["base"]
            if name == check.APP:
                folder = app
                info = dict(target["info"]["properties"])
                info.update(CFBundleVersion=build["CURRENT_PROJECT_VERSION"],
                            CFBundleShortVersionString=build["MARKETING_VERSION"])
            else:
                folder = app / ("Extensions" if name.startswith("DeviceActivityReport") else "PlugIns") / (name + ".appex")
                info = plistlib.loads((check.ROOT / build["INFOPLIST_FILE"]).read_bytes())
                if "NSExtension" in info:
                    values = info["NSExtension"]
                    values["NSExtensionPrincipalClass"] = values["NSExtensionPrincipalClass"].replace("$(PRODUCT_MODULE_NAME)", name)
            folder.mkdir(parents=True)
            info.update(CFBundleIdentifier=build["PRODUCT_BUNDLE_IDENTIFIER"], CFBundleExecutable=name)
            (folder / "Info.plist").write_bytes(plistlib.dumps(info))
            (folder / name).write_bytes(b"fixture")
        return app

    def test_missing_report(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = self.fixture(Path(tmp))
            check.bundle(app)
            (app / "Extensions").rename(app / "WrongFolder")
            with self.assertRaisesRegex(ValueError, "missing bundle"):
                check.bundle(app)

    def test_bad_version_and_class(self):
        with tempfile.TemporaryDirectory() as tmp:
            app = self.fixture(Path(tmp))
            path = app / "PlugIns/ShieldActionExtension.appex/Info.plist"
            info = plistlib.loads(path.read_bytes())
            path.write_bytes(plistlib.dumps(dict(info, CFBundleVersion="999")))
            with self.assertRaisesRegex(ValueError, "version mismatch"):
                check.bundle(app)
            info["NSExtension"]["NSExtensionPrincipalClass"] = "WrongClass"
            path.write_bytes(plistlib.dumps(info))
            with self.assertRaisesRegex(ValueError, "wrong class"):
                check.bundle(app)

    @patch("check.subprocess.run")
    @patch("check.subprocess.check_output")
    def test_mismatched_signing_team(self, output, verify):
        with tempfile.TemporaryDirectory() as tmp:
            app = self.fixture(Path(tmp))

            def signed(command):
                path = Path(command[-1])
                name = path.stem
                build = self.targets[name]["settings"]["base"]
                ent = plistlib.loads((check.ROOT / build["CODE_SIGN_ENTITLEMENTS"]).read_bytes())
                ent["com.apple.developer.team-identifier"] = "TEAM" if name == check.APP else "OTHER"
                ent["application-identifier"] = "PREFIX." + build["PRODUCT_BUNDLE_IDENTIFIER"]
                return plistlib.dumps(ent)

            output.side_effect = signed
            with self.assertRaisesRegex(ValueError, "team mismatch"):
                check.bundle(app, signed=True)
            self.assertEqual(verify.call_count, 2)


if __name__ == "__main__":
    unittest.main()
