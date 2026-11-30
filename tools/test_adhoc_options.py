import copy
import datetime as dt
import hashlib
import plistlib
import tempfile
import unittest
from pathlib import Path

from adhoc_options import export_options, select_identity, write_build_spec


class AdHocOptionsTests(unittest.TestCase):
    def setUp(self):
        self.now = dt.datetime(2026, 10, 25, tzinfo=dt.timezone.utc)
        self.profile = {
            "UUID": "A1234567-1234-1234-1234-123456789ABC",
            "TeamIdentifier": ["ABCDE12345"],
            "ApplicationIdentifierPrefix": ["OLDPREFIX1"],
            "ExpirationDate": dt.datetime(2027, 1, 1),
            "Platform": ["iOS"],
            "ProvisionedDevices": ["test-device"],
            "DeveloperCertificates": [b"test-certificate"],
            "Entitlements": {
                "application-identifier": "OLDPREFIX1.com.example.health",
                "com.apple.developer.team-identifier": "ABCDE12345",
                "com.apple.developer.healthkit": True,
                "get-task-allow": False,
            },
        }

    def options(self, profile=None, **kwargs):
        return export_options(profile or self.profile, kwargs.get("team", "ABCDE12345"), kwargs.get("bundle", "com.example.health"), now=self.now)

    def test_export_is_registered_device_distribution_without_upload(self):
        options = self.options()
        self.assertEqual(options["method"], "release-testing")
        self.assertEqual(options["destination"], "export")
        self.assertEqual(options["provisioningProfiles"], {"com.example.health": self.profile["UUID"]})
        self.assertEqual(options["signingStyle"], "manual")
        self.assertNotIn("testFlightInternalTestingOnly", options)
        self.assertEqual(plistlib.loads(plistlib.dumps(options)), options)

    def test_old_app_prefix_is_preserved_instead_of_assuming_team_prefix(self):
        self.assertEqual(self.options()["teamID"], "ABCDE12345")

    def test_expired_profile_is_rejected(self):
        self.profile["ExpirationDate"] = dt.datetime(2026, 1, 1)
        with self.assertRaisesRegex(ValueError, "expired"):
            self.options()

    def test_unregistered_target_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "Target device"):
            export_options(self.profile, "ABCDE12345", "com.example.health", now=self.now, device="another-phone")

    def test_identity_must_match_a_profile_certificate_and_have_a_private_key(self):
        fingerprint = hashlib.sha1(b"test-certificate").hexdigest().upper()
        self.assertEqual(select_identity(self.profile, f'1) {fingerprint} "Apple Distribution"'), fingerprint)
        with self.assertRaisesRegex(ValueError, "No profile-matching"):
            select_identity(self.profile, "0 valid identities found")

    def test_wrong_team_or_bundle_is_rejected(self):
        with self.assertRaisesRegex(ValueError, "team"):
            self.options(team="ZZZZZ99999")
        with self.assertRaisesRegex(ValueError, "bundle"):
            self.options(bundle="com.other.app")

    def test_development_store_enterprise_and_wildcard_profiles_are_rejected(self):
        for change in ("development", "store", "enterprise", "wildcard", "healthkit", "certificate"):
            with self.subTest(change=change):
                p = copy.deepcopy(self.profile)
                if change == "development": p["Entitlements"]["get-task-allow"] = True
                elif change == "store": p.pop("ProvisionedDevices")
                elif change == "enterprise": p["ProvisionsAllDevices"] = True
                elif change == "wildcard": p["Entitlements"]["application-identifier"] = "OLDPREFIX1.*"
                elif change == "healthkit": p["Entitlements"].pop("com.apple.developer.healthkit")
                elif change == "certificate": p["DeveloperCertificates"] = []
                with self.assertRaises(ValueError): self.options(p)

    def test_distribution_spec_excludes_seed_database_without_changing_original(self):
        source = "name: OuraApp\n    sources:\n      - path: ../../../oura.db\n        buildPhase: resources\n      - path: notes/mobile.ptl\n        buildPhase: resources\n"
        with tempfile.TemporaryDirectory() as folder:
            original = Path(folder, "project.yml")
            generated = Path(folder, "project-adhoc.yml")
            original.write_text(source)
            write_build_spec(original, generated)
            self.assertEqual(original.read_text(), source)
            self.assertNotIn("oura.db", generated.read_text())
            self.assertIn("notes/mobile.ptl", generated.read_text())
            self.assertIn("buildPhase: resources", generated.read_text())


if __name__ == "__main__":
    unittest.main()
