#!/usr/bin/env python3
"""Read-only checks for an Xcode Release archive. Never print the client key."""
import argparse
import base64
import json
import plistlib
import subprocess
from pathlib import Path


def require(condition, message):
    if not condition:
        raise SystemExit("FAIL " + message)


def plist(file):
    with file.open("rb") as stream:
        return plistlib.load(stream)


def check_key(key, ref):
    if key.startswith("sb_publishable_"):
        require(len(key) > 30 and "$(" not in key, "invalid publishable key")
        return
    try:
        header, body, signature = key.split(".")
        claims = json.loads(base64.urlsafe_b64decode(body + "=" * (-len(body) % 4)))
        valid = bool(header and signature and claims.get("role") == "anon" and claims.get("ref") == ref)
    except (ValueError, TypeError, AttributeError):
        valid = False
    require(valid, "expected a public Supabase client key for PantryCents")


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("archive", type=Path)
    parser.add_argument("--unsigned-rehearsal", action="store_true")
    args = parser.parse_args()
    archive = args.archive.resolve()
    app = archive / "Products/Applications/PantryCents.app"
    require(app.is_dir(), "missing PantryCents.app")
    info = plist(app / "Info.plist")
    ref = "lrrzzznsdgclfdmdrsxp"
    require(info["CFBundleIdentifier"] == "com.edgebusinessventures.pantrycents", "recheck bundle ID against App Store Connect")
    require(info["CFBundleSupportedPlatforms"] == ["iPhoneOS"] and info["UIDeviceFamily"] == [1], "iPhone device build required")
    require(int(info["DTSDKName"].replace("iphoneos", "").split(".")[0]) >= 26, "check iOS SDK")
    require(info.get("NSCameraUsageDescription"), "camera purpose string missing")
    require(info["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"] == "AppIcon", "app icon missing")
    require([scheme for item in info["CFBundleURLTypes"] for scheme in item["CFBundleURLSchemes"]] == ["pantrycents"], "unexpected URL scheme")
    require(info.get("PantryCentsGoogleWebSignIn") is True and info.get("PantryCentsAppleSignInEnabled") == "YES", "login providers missing")
    require(info.get("NSLocationWhenInUseUsageDescription") and info.get("NSLocationDefaultAccuracyReduced") is True, "location disclosure missing")
    require(info.get("ITSAppUsesNonExemptEncryption") is False, "review export compliance")
    require(info["PantryCentsSupabaseURL"] == "https://" + ref + ".supabase.co" and info["PantryCentsSupabaseProjectRef"] == ref, "wrong backend")
    check_key(info.get("PantryCentsSupabaseAnonKey", ""), ref)
    for name in ("Assets.car", "catalog.csv", "grocery-list.txt", "PantryCents"):
        require((app / name).stat().st_size > 0, "missing " + name)
    require(not any(p.name.endswith((".xcconfig", ".p8", ".p12", ".env", ".pem")) for p in app.rglob("*")), "unexpected configuration or credential file")
    require((archive / "dSYMs/PantryCents.app.dSYM/Contents/Resources/DWARF/PantryCents").is_file(), "missing symbols")
    permissions = plist(app / "PrivacyInfo.xcprivacy")
    collected = {entry["NSPrivacyCollectedDataType"] for entry in permissions["NSPrivacyCollectedDataTypes"]}
    required = {"EmailAddress", "UserID", "OtherUserContent", "PurchaseHistory", "CoarseLocation", "SearchHistory", "OtherDiagnosticData"}
    require(collected == {"NSPrivacyCollectedDataType" + t for t in required}, "review privacy disclosures")
    require(permissions.get("NSPrivacyTracking") is False and not permissions.get("NSPrivacyTrackingDomains"),
            "review tracking disclosures")
    for item in permissions["NSPrivacyCollectedDataTypes"]:
        require(item.get("NSPrivacyCollectedDataTypeLinked") is True
                and item.get("NSPrivacyCollectedDataTypeTracking") is False
                and item.get("NSPrivacyCollectedDataTypePurposes") == ["NSPrivacyCollectedDataTypePurposeAppFunctionality"],
                "review data use and linkage")
    manifests = list(app.rglob("PrivacyInfo.xcprivacy"))
    for file in manifests:
        manifest = plist(file)
        require(not manifest.get("NSPrivacyTracking") and not manifest.get("NSPrivacyTrackingDomains"), "review tracking in " + file.parent.name)
        for entry in manifest.get("NSPrivacyCollectedDataTypes", []):
            require(not entry.get("NSPrivacyCollectedDataTypeTracking"), "review tracking in " + file.parent.name)
            if file.parent != app:
                print(file.parent.name, entry["NSPrivacyCollectedDataType"])
    if args.unsigned_rehearsal:
        print("Unsigned rehearsal only. Signing and App Store validation still required.")
    else:
        subprocess.run(["codesign", "--verify", "--deep", "--strict", str(app)], check=True)
        require(plist(archive / "Info.plist")["ApplicationProperties"].get("Team") == "P653V38RMK", "wrong signing team")
    print("PASS", info["CFBundleIdentifier"], info["CFBundleShortVersionString"], "build", info["CFBundleVersion"],
          info["DTSDKName"], "minimum OS", info["MinimumOSVersion"], len(manifests), "privacy manifests")


if __name__ == "__main__":
    main()
