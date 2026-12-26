"""Release guards and Pages metadata. No network, real tags, or credentials."""
import importlib.util
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch

ROOT = Path(__file__).resolve().parents[2]


def module(name):
    spec = importlib.util.spec_from_file_location(name, ROOT / "Scripts" / (name + ".py"))
    result = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(result)
    return result


site = module("site-release")
plan = module("release-plan")


class ReleaseChecks(unittest.TestCase):
    def test_version(self):
        self.assertGreater(plan.semver("1.10.0"), plan.semver("1.9.9"))
        for bad in ("v1.0.0", "1.0.0-beta", "1.2", "1.2.03", "1.0.0\n", "1.2.3; exit"):
            with self.assertRaises(ValueError):
                plan.semver(bad)

    def test_prepare_and_reject_existing_tag(self):
        with tempfile.TemporaryDirectory() as folder, patch.object(plan, "git", return_value=""):
            info = Path(folder, "Info.plist")
            info.write_bytes((ROOT / plan.INFO).read_bytes())
            old = plistlib.loads(info.read_bytes())
            with patch.object(plan, "INFO", info):
                version = str(plan.semver(old[plan.VERSION])[0] + 1) + ".0.0"
                plan.prepare(version)
                updated = plistlib.loads(info.read_bytes())
                self.assertEqual(updated[plan.VERSION], version)
                self.assertEqual(int(updated[plan.BUILD]), int(old[plan.BUILD]) + 1)
                with self.assertRaises(ValueError):
                    plan.plan(old[plan.VERSION])
                with patch.object(plan, "git", return_value="v" + version):
                    with self.assertRaises(ValueError):
                        plan.plan(version)

    def test_site_requires_uploaded_stable_mac_dmg(self):
        old_zip = dict(name="Layer-macOS.zip", state="uploaded", size=120)
        dmg = dict(name="Layer-macOS.dmg", state="uploaded", size=140)
        release = dict(tag_name="v1.5.0", draft=False, prerelease=False,
                       assets=[dmg])
        self.assertIsNone(site.download(None))
        for override in (dict(draft=True), dict(prerelease=True), dict(assets=[]),
                         dict(tag_name="v1.5.0-rc1"), dict(assets=[dict(name="other.zip")]),
                         dict(assets=[old_zip]), dict(assets=[old_zip, dict(dmg, state="new")]),
                         dict(assets=[dict(dmg, size=0)])):
            self.assertIsNone(site.download({**release, **override}))
        result = site.download(release)
        self.assertEqual(result["version"], "1.5.0")
        self.assertFalse(result["notarized"])
        self.assertEqual(result["downloadUrl"],
                         "https://github.com/kinrochen/Layer/releases/latest/download/Layer-macOS.dmg")
        self.assertEqual(site.download(dict(release, assets=[old_zip, dmg])), result)
        self.assertTrue(site.download(dict(release, body="<!-- layer-notarized:true -->"))["notarized"])

    @unittest.skipUnless(os.uname().sysname == "Darwin", "uses macOS plutil")
    def test_publish_refuses_without_owner_review(self):
        with tempfile.TemporaryDirectory() as folder:
            gh = Path(folder, "gh")
            gh.write_text('#!/bin/sh\ncase "$2" in\n*/approvals) echo "[]" ;;\n*) exit 7 ;;\nesac\n')
            gh.chmod(0o755)
            env = dict(PATH=folder + ":/usr/bin:/bin:/opt/homebrew/bin:/usr/local/bin",
                       GITHUB_REPOSITORY="kinrochen/Layer", GITHUB_REF="refs/heads/main",
                       GITHUB_SHA=plan.git("rev-parse", "HEAD"), GITHUB_RUN_ID="1",
                       GITHUB_ACTOR="kinrochen", GITHUB_TRIGGERING_ACTOR="kinrochen",
                       GITHUB_EVENT_NAME="workflow_dispatch", PUBLISH="true",
                       VERSION=plistlib.loads((ROOT / plan.INFO).read_bytes())[plan.VERSION])
            p = subprocess.run([ROOT / "Scripts/publish-release.sh"], env=env, capture_output=True, text=True)
            self.assertNotEqual(p.returncode, 0)
            self.assertIn("Missing release approval", p.stderr)


if __name__ == "__main__":
    unittest.main()
