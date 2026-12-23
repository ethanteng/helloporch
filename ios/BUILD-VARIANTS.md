# TestFlight, development and fallback builds

Use the same feature branches and shared application code for every build. Apple
approved Cell2Jack DriverKit distribution on 2026-11-10 (request 8AR5R3NKZD), so
the TestFlight build is now `Porch`, with the driver, for every device: iPhones and
iPads, bedside or family. The first was 0.1.0 (76.1). `PorchFamily`, the same app
without the driver, stays only as a fallback that has to be chosen by hand.

| Use | Xcode scheme | Cell2Jack driver | Installation |
| --- | --- | --- | --- |
| Every TestFlight tester, Mom's bedside iPad included | `Porch` | Included; optional and off by default | TestFlight (`variant=cell2jack`, the default); no Developer Mode |
| Testing on your own devices | `Porch` | Included; optional and off by default | Development signing, install from the Mac |
| Fallback only | `PorchFamily` | Excluded | TestFlight (`variant=family`), chosen by hand |

All use the existing `com.ethanteng.helloporch` app identity and ordinary Porch
UI. They replace one another on the same device. The driver only runs on an iPad
with an M chip and iPadOS 16 or later, once it's turned on in Settings → Porch.
Family iPhones use the touchscreen. A bedside iPad without an M chip uses the
Porch phone adapter or the touchscreen, and Porch doesn't try the driver there. Never install a
`PorchFamily` build on a bedside that uses a Cell2Jack plugged straight in,
since it has no driver. Mom's iPad is one of those bedsides. It moved from
development builds to the TestFlight build on 2026-11-14, so it gets every
TestFlight upload.

## Developing features

- Bring current `main` into feature branches, preserving Cell2Jack integration.
- App sources, frameworks, and feature resources are shared build phases. Add new
  feature files to those shared phases so both variants receive them. Each variant
  has one resource phase of its own, holding only its Settings bundle:
  `Porch/Settings.bundle` has the driver settings and acknowledgements, and
  `Porch/FamilySettings/Settings.bundle` has only the acknowledgements.
- Keep standard USB/Bluetooth keypad and touchscreen paths independent of
  Cell2Jack. Family builds compile out the USB transport/bridge, omit DriverKit
  entitlements and driver settings, and hide the Cell2Jack caregiver section.
- Test new features normally, in `Porch`. CI still builds `PorchFamily` and runs
  the family app's tests on an iPhone simulator with it, so keep it building.
  Update configuration-specific settings in both app targets when necessary.

## TestFlight workflow

**Upload Porch to TestFlight** defaults to `variant=cell2jack` and
`verify_only=true`. After verification succeeds, explicitly choose
`verify_only=false` to upload. That run also deploys the calling server as before.
Uploading does not itself invite testers or publish to the App Store. Keep existing
internal/external TestFlight groups and beta review requirements.

The upload runs on GitHub's `xcode-27` runner with Xcode 27.2, or on a paid Mac
with `mac=namespace` ([below](#when-githubs-macs-are-slow-or-stuck)). The script
requires iOS SDK 27.1 or later for [edge-to-edge layouts and vertical bars on
iPhone Duo](https://developer.apple.com/iphone-duo/prepare/).

Bedside iPads now run TestFlight builds, and two things follow from that:

- TestFlight builds expire after 90 days. Upload a newer build before then, or
  Porch stops opening on the bedside.
- iOS closes Porch to update it and doesn't reopen it. The bedside's clock stays
  gone until someone opens Porch, so expect that after an upload if TestFlight's
  automatic updates are on there.

Don't upload `variant=family` in the normal course: its build number would be
higher than the driver build's, so it would replace the driver build on every
tester's device. Choose it only as a deliberate fallback, such as if a driver
build can't pass beta review. Family verification needs only the app profile, and
checks that the signed archive and exported IPA contain no driver or driver
settings and request no DriverKit entitlements.

`variant=cell2jack` selects `Porch` and retains the stricter app/driver profile,
certificate, signature, USB matching, and matching build-number checks. Its
driver profile, **Porch Cell2Jack TestFlight**, was regenerated with Apple's grant
on 2026-11-10 and is the `IOS_DRIVER_APPSTORE_PROFILE` secret. Apple granted the
Cell2Jack's vendor (`idVendor` 6790) without a product, and App Store validation
rejects a driver signature that asks for anything else, so the driver's
distribution entitlement names only the vendor. The driver's `IOKitPersonalities`
still match only the Cell2Jack (product 29987, device release 612, configuration 1,
interface 0), and the check requires that.

Do not strip a driver from an already signed archive or reuse a development
profile for TestFlight. Build the intended variant from the start.

## When GitHub's Macs are slow or stuck

GitHub's Macs are free for this public repository, but it sometimes has none to
give, and a simulator can stall the ones it does. The iOS workflows can use
[Namespace](https://namespace.so)'s Macs instead, which charge by the minute:

- **A pull request:** add the `namespace` label, then push, or close and reopen it.
  Re-running an earlier run doesn't notice a new label. Every later push uses
  Namespace too, until the label comes off.
- **main:** re-run the **iPhone and iPad build**. Any re-run there uses Namespace.
- **TestFlight:** choose `mac=namespace`. Porch's signing keys are then used on
  Namespace's Mac. Try it with `verify_only=true` first.

To set it up:

1. Under **Settings → Actions → General**, choose **Require approval for all
   external contributors**. A pull request from a fork can change the workflow to
   ask for a Namespace Mac itself, so read its workflow changes before approving.
2. Give the **Namespace Runners** GitHub app access to this repository.
   Namespace's other app, Namespace for GitHub, doesn't supply Macs.
3. Under **Settings → Secrets and variables → Actions → Variables**, set
   `MAC_FALLBACK` to `nscloud-macos-tahoe-arm64-6x14`. Its image must include the
   Xcode that the workflows' `DEVELOPER_DIR` names, so check [Namespace's image
   updates](https://global.namespaceapis.com/feed/images/githubrunner.rss) when
   changing either.

To turn it off, delete `MAC_FALLBACK`: everything goes back to GitHub's Macs. To
rule out paid Macs altogether, also remove the Namespace Runners
app's access.

Local package/configuration checks:

```bash
python3 ios/scripts/check-build-variants.py
python3 -m unittest discover -s ios/scripts -p 'test_distribution_profiles.py'
```
