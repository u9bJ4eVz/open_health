"""Validate decoded Apple provisioning metadata and prepare a local Ad Hoc export.

Xcode remains responsible for certificate trust, signing and entitlement validation.
No upload, credential import or developer-account mutation happens here.
"""
import argparse
import datetime as dt
import hashlib
import plistlib
import re
import uuid
from pathlib import Path


def export_options(profile, team, bundle, *, now=None, device=None):
    if not re.fullmatch(r"[A-Z0-9]{10}", team or ""):
        raise ValueError("Supply your 10-character signing team ID")
    if not re.fullmatch(r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+", bundle or ""):
        raise ValueError("Supply the existing app's explicit bundle identifier")
    if team not in profile.get("TeamIdentifier", []):
        raise ValueError("Provisioning profile belongs to a different signing team")
    entitlements = profile.get("Entitlements", {})
    prefixes = profile.get("ApplicationIdentifierPrefix", [])
    expected = {prefix + "." + bundle for prefix in prefixes if isinstance(prefix, str)}
    if entitlements.get("application-identifier") not in expected:
        raise ValueError("Provisioning profile does not match the exact bundle identifier")
    if entitlements.get("com.apple.developer.team-identifier") != team:
        raise ValueError("Profile entitlement has a different team identifier")
    if "iOS" not in profile.get("Platform", []):
        raise ValueError("An iOS provisioning profile is required")
    if entitlements.get("get-task-allow") is not False or profile.get("ProvisionsAllDevices"):
        raise ValueError("An Ad Hoc distribution profile, not development or enterprise, is required")
    devices = profile.get("ProvisionedDevices", [])
    if not isinstance(devices, list) or not devices or not all(isinstance(v, str) and v for v in devices):
        raise ValueError("Ad Hoc profile must contain registered devices")
    if device and device not in devices:
        raise ValueError("Target device is not registered in this provisioning profile")
    if entitlements.get("com.apple.developer.healthkit") is not True:
        raise ValueError("Enable HealthKit for the app ID and regenerate the provisioning profile")
    if not any(isinstance(c, bytes) and c for c in profile.get("DeveloperCertificates", [])):
        raise ValueError("Profile contains no signing certificates")
    expiry = profile.get("ExpirationDate")
    if not isinstance(expiry, dt.datetime):
        raise ValueError("Profile expiration date is missing")
    expiry = expiry.replace(tzinfo=dt.timezone.utc) if expiry.tzinfo is None else expiry
    now = now or dt.datetime.now(dt.timezone.utc)
    if expiry <= now:
        raise ValueError("Provisioning profile has expired; regenerate it before building")
    try:
        profile_id = str(uuid.UUID(profile.get("UUID", ""))).upper()
    except (ValueError, AttributeError, TypeError) as exc:
        raise ValueError("Provisioning profile UUID is invalid") from exc
    return {
        "method": "release-testing",
        "destination": "export",
        "teamID": team,
        "signingStyle": "manual",
        "signingCertificate": "Apple Distribution",
        "provisioningProfiles": {bundle: profile_id},
        "manageAppVersionAndBuildNumber": False,
        "stripSwiftSymbols": True,
    }


def select_identity(profile, report):
    """Match a profile certificate to a locally available signing identity/private key."""
    fingerprints = set(re.findall(r"\b[0-9A-Fa-f]{40}\b", report.upper()))
    for certificate in profile.get("DeveloperCertificates", []):
        if isinstance(certificate, bytes):
            fingerprint = hashlib.sha1(certificate).hexdigest().upper()
            if fingerprint in fingerprints:
                return fingerprint
    raise ValueError("No profile-matching signing identity with a private key is available in this Mac's Keychain")


def write_build_spec(source, destination):
    """Exclude the author's optional personal seed DB without editing the local spec."""
    result = []
    skip_indent = None
    for line in Path(source).read_text().splitlines(keepends=True):
        indent = len(line) - len(line.lstrip())
        if skip_indent is not None:
            if not line.strip() or indent > skip_indent:
                continue
            skip_indent = None
        if re.fullmatch(r"\s*- path: \.\./\.\./\.\./oura\.db\s*", line):
            skip_indent = indent
            continue
        result.append(line)
    Path(destination).write_text("".join(result))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)
    profile_cmd = sub.add_parser("profile")
    profile_cmd.add_argument("--profile", required=True, type=Path)
    profile_cmd.add_argument("--team", required=True)
    profile_cmd.add_argument("--bundle", required=True)
    profile_cmd.add_argument("--device")
    profile_cmd.add_argument("--identities", required=True, type=Path)
    profile_cmd.add_argument("--out", required=True, type=Path)
    spec_cmd = sub.add_parser("spec")
    spec_cmd.add_argument("source", type=Path)
    spec_cmd.add_argument("destination", type=Path)
    args = parser.parse_args()
    try:
        if args.command == "spec":
            write_build_spec(args.source, args.destination)
        else:
            profile = plistlib.loads(args.profile.read_bytes())
            options = export_options(profile, args.team, args.bundle, device=args.device)
            options["signingCertificate"] = select_identity(profile, args.identities.read_text())
            args.out.write_bytes(plistlib.dumps(options))
    except (ValueError, OSError, plistlib.InvalidFileException) as exc:
        parser.exit(1, f"Ad Hoc preflight: {exc}\n")


if __name__ == "__main__":
    main()
