import datetime as dt
import plistlib
import subprocess
import tempfile
import unittest
from types import SimpleNamespace
from pathlib import Path
from unittest.mock import patch

from distribution_profiles import COMMUNICATES, DRIVER, USB, main, validate_pair, validate_profile, verify_bundle

TEAM = "TESTTEAM42"
APP = "example.porch"
DRIVER_ID = APP + ".usbdriver"


def profile(driver=False):
    return {
        "Name": "Test driver" if driver else "Test app", "UUID": "driver" if driver else "app",
        "TeamIdentifier": [TEAM], "Platform": ["iOS"],
        "ExpirationDate": dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=1),
        "DeveloperCertificates": [b"synthetic shared certificate"],
        "Entitlements": {
            "application-identifier": TEAM + "." + (DRIVER_ID if driver else APP),
            "beta-reports-active": True, "get-task-allow": False,
            **({DRIVER: True, USB: [{"idVendor": 6790, "idProduct": 29987}]} if driver else
               {"aps-environment": "production", COMMUNICATES: True, "com.apple.developer.associated-domains": "*"})}}


class TestFlightSDKTests(unittest.TestCase):
    def test_requires_sdk_27_1_before_preparing_signing(self):
        script = Path(__file__).with_name("testflight.sh")
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            xcrun = path / "xcrun"
            xcrun.write_text('#!/bin/sh\nprintf "%s\\n" "$TEST_SDK_VERSION"\n')
            xcrun.chmod(0o755)
            # Stop at the first signing setup command without touching signing files.
            mkdir = path / "mkdir"
            mkdir.write_text("#!/bin/sh\nexit 42\n")
            mkdir.chmod(0o755)
            env = dict.fromkeys(("APPLE_TEAM_ID", "IOS_BUNDLE_ID", "ASC_KEY_ID", "ASC_ISSUER_ID",
                                 "ASC_PRIVATE_KEY", "IOS_DISTRIBUTION_P12", "IOS_DISTRIBUTION_PASSWORD",
                                 "IOS_APPSTORE_PROFILE", "GITHUB_RUN_NUMBER", "GITHUB_RUN_ATTEMPT"), "test")
            env.update(PATH=folder, HOME=str(Path.home()), RUNNER_TEMP=folder,
                       PORCH_DISTRIBUTION_VARIANT="family")
            for version, expected in [("26.5", 1), ("27.0", 1), ("27.0.9", 1), ("invalid", 1),
                                      ("27.1", 42), ("27.1.0", 42), ("27.2", 42), ("28.0", 42)]:
                with self.subTest(version=version):
                    result = subprocess.run(["/bin/bash", str(script)], capture_output=True, text=True,
                                            env={**env, "TEST_SDK_VERSION": version})
                    self.assertEqual(result.returncode, expected, result.stderr)
                    if expected == 1:
                        self.assertIn("iOS SDK 27.1 or later", result.stderr)


class DistributionProfileTests(unittest.TestCase):
    def test_family_prepare_needs_only_app_profile_and_exports_only_app(self):
        candidate = profile()
        del candidate["Entitlements"][COMMUNICATES]
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder)
            (path / "profile.plist").write_bytes(plistlib.dumps(candidate))
            with patch("sys.argv", ["profiles", "prepare", "--variant", "family", "--directory", folder,
                                    "--team", TEAM, "--app-id", APP, "--driver-id", DRIVER_ID]):
                main()
            options = plistlib.loads((path / "ExportOptions.plist").read_bytes())
            self.assertEqual(options["provisioningProfiles"], {APP: "app"})
            self.assertFalse((path / "driver-profile-uuid").exists())

    def test_family_still_requires_production_push(self):
        candidate = profile()
        del candidate["Entitlements"]["aps-environment"]
        with self.assertRaisesRegex(ValueError, "Push Notifications"):
            validate_profile(candidate, TEAM, APP, communicates=False)

    def test_app_profile_needs_associated_domains_for_invitation_links(self):
        candidate = profile()
        del candidate["Entitlements"]["com.apple.developer.associated-domains"]
        with self.assertRaisesRegex(ValueError, "Associated Domains"):
            validate_profile(candidate, TEAM, APP, communicates=False)
        candidate["Entitlements"]["com.apple.developer.associated-domains"] = ["applinks:example.com"]
        with self.assertRaisesRegex(ValueError, "Associated Domains"):
            validate_profile(candidate, TEAM, APP, communicates=False)
        candidate["Entitlements"]["com.apple.developer.associated-domains"] = ["applinks:helloporch.store"]
        validate_profile(candidate, TEAM, APP, communicates=False)

    def test_family_rejects_accidentally_embedded_driver(self):
        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)
            (bundle / "SystemExtensions" / "unexpected.dext").mkdir(parents=True)
            with self.assertRaisesRegex(ValueError, "must not embed"):
                verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")

    def test_family_requires_acknowledgements(self):
        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)
            (bundle / "Settings.bundle").mkdir()
            (bundle / "Settings.bundle" / "Root.plist").write_bytes(plistlib.dumps(
                {"PreferenceSpecifiers": [{"Type": "PSGroupSpecifier", "Title": "Porch"}]}))
            with patch("distribution_profiles.decode_profile", return_value=profile()):
                with self.assertRaisesRegex(ValueError, "acknowledgements"):
                    verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")

    def test_family_rejects_driver_settings(self):
        with tempfile.TemporaryDirectory() as folder:
            bundle = Path(folder)
            (bundle / "Settings.bundle").mkdir()
            (bundle / "Settings.bundle" / "Root.plist").write_bytes(plistlib.dumps(
                {"PreferenceSpecifiers": [{"Type": "PSGroupSpecifier", "FooterText": "Enable the Cell2Jack driver"}]}))
            with patch("distribution_profiles.decode_profile", return_value=profile()):
                with self.assertRaisesRegex(ValueError, "driver settings"):
                    verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")

    def test_family_signed_bundle_checks_signer_and_forbids_driver_entitlements(self):
        candidate = profile()
        for driver_entitlement, links in [(False, True), (True, True), (False, False)]:
            with self.subTest(driver_entitlement=driver_entitlement, links=links), tempfile.TemporaryDirectory() as folder:
                bundle = Path(folder)
                (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": APP, "CFBundleVersion": "1"}))
                (bundle / "Settings.bundle").mkdir()
                (bundle / "Settings.bundle" / "Acknowledgements.plist").write_bytes(plistlib.dumps(
                    {"PreferenceSpecifiers": [{"Type": "PSGroupSpecifier", "Title": "PhoneNumberKit"}]}))
                entitlements = {"application-identifier": TEAM + "." + APP,
                                "com.apple.developer.team-identifier": TEAM, "aps-environment": "production"}
                if driver_entitlement:
                    entitlements[COMMUNICATES] = True
                if links:
                    entitlements["com.apple.developer.associated-domains"] = ["applinks:helloporch.store"]
                def codesign(command, **kwargs):
                    for value in command:
                        if value.startswith("--extract-certificates="):
                            Path(value.split("=", 1)[1] + "0").write_bytes(candidate["DeveloperCertificates"][0])
                    return SimpleNamespace(stdout=plistlib.dumps(entitlements))
                with patch("distribution_profiles.decode_profile", return_value=candidate), \
                     patch("distribution_profiles.subprocess.run", side_effect=codesign):
                    if driver_entitlement:
                        with self.assertRaisesRegex(ValueError, "must not request DriverKit"):
                            verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")
                    elif not links:
                        with self.assertRaisesRegex(ValueError, "Associated Domains"):
                            verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")
                    else:
                        result = verify_bundle(bundle, TEAM, APP, DRIVER_ID, "family")
                        self.assertEqual(len(result), 1)
                        self.assertIn("signerSHA256", result[0])

    def test_cell2jack_signed_bundle_requests_what_apple_granted_and_matches_only_the_cell2jack(self):
        # Apple's grant on 2026-11-10 covers the Cell2Jack's vendor, without a product.
        driver_profile = profile(True)
        driver_profile["Entitlements"][USB] = [{"idVendor": 6790}]
        cell2jack = {"IOProviderClass": "IOUSBHostInterface", "idVendor": 6790, "idProduct": 29987,
                     "bcdDevice": 612, "bConfigurationValue": 1, "bInterfaceNumber": 0}
        cases = [("granted", [{"idVendor": 6790}], cell2jack, True, None),
                 ("product in signature", [{"idVendor": 6790, "idProduct": 29987}], cell2jack, True, "exactly the USB access"),
                 ("other product", [{"idVendor": 6790}], {**cell2jack, "idProduct": 1}, True, "only the Cell2Jack"),
                 ("no device release", [{"idVendor": 6790}],
                  {key: value for key, value in cell2jack.items() if key != "bcdDevice"}, True, "only the Cell2Jack"),
                 ("no display name", [{"idVendor": 6790}], cell2jack, False, "CFBundleDisplayName")]
        for name, signed_usb, personality, display_name, error in cases:
            with self.subTest(name), tempfile.TemporaryDirectory() as folder:
                bundle = Path(folder)
                dext = bundle / "SystemExtensions" / (DRIVER_ID + ".dext")
                dext.mkdir(parents=True)
                (bundle / "Info.plist").write_bytes(plistlib.dumps({"CFBundleIdentifier": APP, "CFBundleVersion": "7"}))
                driver_info = {"CFBundleIdentifier": DRIVER_ID, "CFBundleVersion": "7",
                               "IOKitPersonalities": {"PorchCell2JackDriver": personality}}
                if display_name:
                    driver_info["CFBundleDisplayName"] = "Cell2Jack USB Driver"
                (dext / "Info.plist").write_bytes(plistlib.dumps(driver_info))
                signatures = {
                    str(bundle): {"application-identifier": TEAM + "." + APP, "com.apple.developer.team-identifier": TEAM,
                                  "aps-environment": "production", COMMUNICATES: True,
                                  "com.apple.developer.associated-domains": ["applinks:helloporch.store"]},
                    str(dext): {"application-identifier": TEAM + "." + DRIVER_ID, "com.apple.developer.team-identifier": TEAM,
                                DRIVER: True, USB: signed_usb}}
                def codesign(command, **kwargs):
                    for value in command:
                        if value.startswith("--extract-certificates="):
                            Path(value.split("=", 1)[1] + "0").write_bytes(profile()["DeveloperCertificates"][0])
                    return SimpleNamespace(stdout=plistlib.dumps(signatures.get(command[-1], {})))
                decode = lambda path: driver_profile if path.name == "embedded.provisionprofile" else profile()
                with patch("distribution_profiles.decode_profile", side_effect=decode), \
                     patch("distribution_profiles.subprocess.run", side_effect=codesign):
                    if error:
                        with self.assertRaisesRegex(ValueError, error):
                            verify_bundle(bundle, TEAM, APP, DRIVER_ID)
                    else:
                        self.assertEqual(len(verify_bundle(bundle, TEAM, APP, DRIVER_ID)), 2)

    def test_separate_profiles_keep_both_bundle_ids(self):
        result = validate_pair(profile(), profile(True), TEAM, APP, DRIVER_ID)
        self.assertEqual([item["bundleID"] for item in result], [APP, DRIVER_ID])

    def test_actual_portal_shape_without_driver_grants_is_rejected(self):
        candidate = profile(True)
        del candidate["Entitlements"][DRIVER]
        del candidate["Entitlements"][USB]
        with self.assertRaisesRegex(ValueError, "not authorized the DriverKit"):
            validate_pair(profile(), candidate, TEAM, APP, DRIVER_ID)

    def test_wildcard_development_usb_is_not_distribution_permission(self):
        candidate = profile(True)
        candidate["Entitlements"][USB] = [{"idVendor": "*"}]
        with self.assertRaisesRegex(ValueError, "lacks USB distribution permission"):
            validate_profile(candidate, TEAM, DRIVER_ID, True)

    def test_vendor_grant_covers_restricted_product(self):
        candidate = profile(True)
        candidate["Entitlements"][USB] = [{"idVendor": 6790}]
        validate_profile(candidate, TEAM, DRIVER_ID, True)

    def test_a_grant_beyond_the_cell2jack_is_rejected(self):
        candidate = profile(True)
        candidate["Entitlements"][USB] = [{"idVendor": 6790}, {"idVendor": 1}]
        with self.assertRaisesRegex(ValueError, "beyond the Cell2Jack"):
            validate_profile(candidate, TEAM, DRIVER_ID, True)

    def test_other_vendor_or_product_cannot_authorize_cell2jack(self):
        for grant in [{"idVendor": 1, "idProduct": 29987}, {"idVendor": 6790, "idProduct": 1}]:
            with self.subTest(grant=grant):
                candidate = profile(True)
                candidate["Entitlements"][USB] = [grant]
                with self.assertRaisesRegex(ValueError, "lacks USB"):
                    validate_profile(candidate, TEAM, DRIVER_ID, True)

    def test_development_ad_hoc_enterprise_and_wrong_platform_are_rejected(self):
        for modification in [{"ProvisionedDevices": ["test-device"]}, {"ProvisionsAllDevices": True},
                             {"Platform": ["OSX"]}, {"TeamIdentifier": ["OTHERTEAM"]},
                             {"ExpirationDate": dt.datetime.now(dt.timezone.utc) - dt.timedelta(days=1)}]:
            with self.subTest(modification=modification):
                candidate = profile(True)
                candidate.update(modification)
                with self.assertRaises(ValueError):
                    validate_profile(candidate, TEAM, DRIVER_ID, True)

    def test_required_app_store_and_app_capabilities_cannot_be_omitted(self):
        for key in ["beta-reports-active", "aps-environment", COMMUNICATES]:
            with self.subTest(key=key):
                candidate = profile()
                del candidate["Entitlements"][key]
                with self.assertRaises(ValueError):
                    validate_profile(candidate, TEAM, APP)

    def test_wrong_application_id_and_debuggable_profile_are_rejected(self):
        for key, value in [("application-identifier", TEAM + "." + DRIVER_ID), ("get-task-allow", True)]:
            with self.subTest(key=key):
                candidate = profile()
                candidate["Entitlements"][key] = value
                with self.assertRaises(ValueError):
                    validate_profile(candidate, TEAM, APP)

    def test_nonoverlapping_certificates_are_rejected(self):
        candidate = profile(True)
        candidate["DeveloperCertificates"] = [b"different certificate"]
        with self.assertRaisesRegex(ValueError, "common distribution certificate"):
            validate_pair(profile(), candidate, TEAM, APP, DRIVER_ID)


if __name__ == "__main__":
    unittest.main()
