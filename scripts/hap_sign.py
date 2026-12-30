#!/usr/bin/env python3
"""Sign and verify Aster HAPs with the platform tool. Never publish from here."""
import argparse
import base64
import json
import os
from pathlib import Path
import re
import secrets
import subprocess
import tempfile
import time
import uuid
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
ALG = ["-signAlg", "SHA256withECDSA"]


def certificates(data):
    blocks = re.findall(rb"-----BEGIN CERTIFICATE-----(.*?)-----END CERTIFICATE-----", data, re.S)
    if not blocks:
        raise ValueError("PEM certificate required")
    return [base64.b64decode(b"".join(b.split()), validate=True) for b in blocks]


def checked_profile(content, chain, bundle, expected_type):
    info = content["bundle-info"]
    validity = content["validity"]
    if not validity["not-before"] <= time.time() < validity["not-after"]:
        raise ValueError("Inactive provisioning profile")
    if content["type"] != expected_type or info["bundle-name"] != bundle:
        raise ValueError("Unexpected profile type or bundle identifier")
    field = "development-certificate" if content["type"] == "debug" else "distribution-certificate"
    if certificates(info[field].encode()) != [certificates(chain.read_bytes())[0]]:
        raise ValueError("Profile is for another signing certificate")
    if info["apl"] != "normal" or any(content.get("acls", {}).get("allowed-acls", [])):
        raise ValueError("Aster requires only normal application privileges")


def check_payload(original, signed):
    with ZipFile(original) as before, ZipFile(signed) as after:
        for archive in (before, after):
            if len(archive.namelist()) != len(set(archive.namelist())) or archive.testzip():
                raise ValueError("Invalid or duplicate HAP entries")
        added = set(after.namelist()) - set(before.namelist())
        if added - {".pages.info"}:
            raise ValueError("Unexpected files added while signing")
        for filename in before.namelist():
            if before.read(filename) != after.read(filename):
                raise ValueError(f"Signing changed {filename}")


class HapTool:
    def __init__(self, jar, folder):
        self.jar = Path(jar).resolve(strict=True)
        self.folder = Path(folder).resolve(strict=True)

    def invoke(self, operation, *args, console=False, reject=False):
        # Real signing passwords go directly to the SDK's interactive terminal.
        result = subprocess.run(["java", "-jar", self.jar, operation, *args], cwd=self.folder,
                                stdin=None if console else subprocess.DEVNULL,
                                stdout=None if console else subprocess.PIPE,
                                stderr=None if console else subprocess.STDOUT)
        if reject:
            if result.returncode == 0:
                raise ValueError(f"Unexpected success for negative test of {operation}")
        elif result.returncode:
            raise RuntimeError(f"SDK {operation} failed with status {result.returncode}")

    def inspect(self, profile):
        result = self.folder / "checked-profile.json"
        result.unlink(missing_ok=True)
        self.invoke("verify-profile", "-inFile", profile, "-outFile", result)
        data = json.loads(result.read_text())
        if data["verifiedPassed"] is not True:
            raise ValueError("Invalid provisioning signature")
        return data["content"]

    def verify(self, signed, chain, profile):
        extracted = self.folder / "embedded.p7b"
        certs = self.folder / "embedded.cer"
        self.invoke("verify-app", "-inFile", signed, "-outCertChain", certs, "-outProfile", extracted)
        if extracted.read_bytes() != profile.read_bytes():
            raise ValueError("Unexpected embedded profile")
        if sorted(certificates(chain.read_bytes())) != sorted(certificates(certs.read_bytes())):
            raise ValueError("Unexpected embedded certificate chain")

    def sign(self, source, chain, profile, store, alias, temporary_password=None):
        app = json.loads((ROOT / "apps/harmony/AppScope/app.json5").read_text())["app"]
        with ZipFile(source) as archive:
            manifest = json.loads(archive.read("module.json"))
        if any(manifest["app"][k] != app[k] for k in ("bundleName", "versionCode", "versionName")):
            raise ValueError("This HAP does not match Aster")
        if manifest["app"].get("debug", False) and not temporary_password:
            raise ValueError("Use a release HAP for production")
        checked_profile(self.inspect(profile), chain, app["bundleName"],
                        "debug" if temporary_password else "release")
        output = self.folder / "aster-signed.hap"
        credentials = (["-keystorePwd", temporary_password, "-keyPwd", temporary_password]
                       if temporary_password else ["-pwdInputMode", "1"])
        self.invoke("sign-app", "-mode", "localSign", "-keyAlias", alias, "-appCertFile", chain,
                    "-profileFile", profile, "-profileSigned", "1", "-inFile", source,
                    "-compatibleVersion", str(manifest["app"]["minAPIVersion"]), *ALG,
                    "-keystoreFile", store, *credentials, "-outFile", output, console=not temporary_password)
        self.verify(output, chain, profile)
        check_payload(source, output)
        return output


def test_signing(jar, source):
    """An ephemeral hierarchy tests SDK interoperability. It grants no device access."""
    with tempfile.TemporaryDirectory(dir=source.parent) as work:
        tool = HapTool(jar, work)
        folder = tool.folder
        secret = secrets.token_hex(18)
        keys = folder / "test.p12"
        store = ["-keystoreFile", keys, "-keystorePwd", secret, "-keyPwd", secret]
        key = ["-keyAlg", "ECC", "-keySize", "NIST-P-256"]
        root = "O=Aster QA,CN=Aster test root"
        tool.invoke("generate-ca", "-keyAlias", "root", "-subject", root, "-validity", "2",
                    "-basicConstraintsPathLen", "1", *key, *store, *ALG, "-outFile", "root.cer")
        for alias in ("app", "profile"):
            issuer = "O=Aster QA,CN=" + alias + " CA"
            ca = alias + "ca"
            tool.invoke("generate-ca", "-keyAlias", ca, "-subject", issuer, "-validity", "2",
                        "-issuerKeyAlias", "root", "-issuerKeyPwd", secret, "-issuer", root,
                        *key, *store, *ALG, "-outFile", ca + ".cer")
            tool.invoke("generate-keypair", "-keyAlias", alias, *key, *store)
            tool.invoke(f"generate-{alias}-cert", "-keyAlias", alias, "-subject", "O=Aster QA,CN=Test " + alias,
                        "-validity", "1", "-issuerKeyAlias", ca, "-issuerKeyPwd", secret, "-issuer", issuer,
                        "-rootCaCertFile", "root.cer", "-subCaCertFile", ca + ".cer", "-outForm", "certChain",
                        *store, *ALG, "-outFile", alias + ".cer")
        chain = folder / "app.cer"
        cert = chain.read_text().split("-----END CERTIFICATE-----")[0] + "-----END CERTIFICATE-----\n"
        now = int(time.time())
        bundle = json.loads((ROOT / "apps/harmony/AppScope/app.json5").read_text())["app"]["bundleName"]
        template = {
            "version-name": "2.0.0", "version-code": 2, "uuid": str(uuid.uuid4()), "type": "debug",
            "validity": {"not-before": now - 1, "not-after": now + 7200},
            "bundle-info": {"developer-id": "Aster QA", "development-certificate": cert,
                            "bundle-name": bundle, "apl": "normal", "app-feature": "hos_normal_app"},
            "acls": {"allowed-acls": []}, "permissions": {"restricted-permissions": []},
            "debug-info": {"device-ids": [], "device-id-type": "udid"}, "issuer": "Aster QA"
        }
        (folder / "test.json").write_text(json.dumps(template))
        profile = folder / "test.p7b"
        tool.invoke("sign-profile", "-mode", "localSign", "-keyAlias", "profile", "-profileCertFile",
                    "profile.cer", "-inFile", "test.json", *store, *ALG, "-outFile", profile)
        signed = tool.sign(source, chain, profile, keys, "app", secret)
        corrupted = bytearray(signed.read_bytes())
        with ZipFile(signed) as archive:
            code = archive.getinfo("ets/modules.abc")
            corrupted[code.header_offset + code.compress_size // 2] ^= 1
        (folder / "damaged.hap").write_bytes(corrupted)
        tool.invoke("verify-app", "-inFile", "damaged.hap", "-outCertChain", "bad.cer",
                    "-outProfile", "bad.p7b", reject=True)
        for other in ("invalid.bundle", bundle):
            try:
                checked_profile(template, folder / "profile.cer" if other == bundle else chain, other, "debug")
            except ValueError:
                continue
            raise AssertionError("Accepted the wrong certificate or bundle")
        print("PASS: ephemeral HAP signing, certificate chain, profile, unchanged payload and tamper rejection")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--tool", type=Path, required=True)
    parser.add_argument("--source", type=Path, required=True)
    parser.add_argument("--self-test", action="store_true")
    parser.add_argument("--profile", type=Path)
    parser.add_argument("--chain", type=Path)
    parser.add_argument("--keystore", type=Path)
    parser.add_argument("--alias")
    parser.add_argument("--out", type=Path)
    args = parser.parse_args()
    source = args.source.resolve(strict=True)
    signing = [args.profile, args.chain, args.keystore, args.alias, args.out]
    if args.self_test:
        if any(signing):
            parser.error("Test keys and production inputs must be kept separate")
        test_signing(args.tool, source)
        return
    if not all(signing) or not os.isatty(0):
        parser.error("Production signing needs a terminal, profile, PEM chain, keystore, alias and output")
    if args.out.suffix != ".hap" or args.out.exists():
        parser.error("Choose a new output HAP")
    with tempfile.TemporaryDirectory(dir=args.out.parent) as work:
        tool = HapTool(args.tool, work)
        signed = tool.sign(source, args.chain.resolve(strict=True), args.profile.resolve(strict=True),
                           args.keystore.resolve(strict=True), args.alias)
        os.link(signed, args.out)
    print("Verified", args.out)


if __name__ == "__main__":
    main()
