#!/usr/bin/env python3
"""Build and check the public OpenHarmony variant in a disposable directory."""
import base64
import hashlib
import json
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile
from zipfile import ZipFile

from hap_sign import test_signing

ROOT = Path(__file__).resolve().parents[1]
OUT = ROOT / "target" / "open-harmony"
CACHE = OUT / "cache"
RELEASE = "6.1-Release"
SDK = "6.1.0.31"
API = 23
SDK_SHA256 = "b833b75a64ee46bbd7880921abbb49b733ec5c8171b6684c9b524d57f624cee0"
HVIGOR = "6.23.7"
# The published archives bundle their entire dependency trees. No npm lifecycle scripts.
TOOLS = {
    "hvigor": "3GryVy7IY38QJeqztaLOTtCIFdJ4+tPEozDolR7UO9ayW0/fbSvUuqW5D2l/x7LSZHIdMGzp9v2UF7Xb9AtY7Q==",
    "hvigor-ohos-plugin": "UKfrwBxylMpP6yr7v6XRjl3+L6/1LMsRiga+dxf7Kp6ndLrKc4UcD8uCTL/12PZcqhMGt1GOvRK60GMelVITVA==",
}


def download(url, path, algorithm, expected):
    if not path.is_file():
        partial = path.with_suffix(path.suffix + ".partial")
        subprocess.run(["curl", "-fSsL", "--proto", "=https", "--retry", "3", "--max-time", "900",
                        "--output", partial, url], check=True)
    else:
        partial = path
    with partial.open("rb") as stream:
        actual = hashlib.file_digest(stream, algorithm).digest()
    if actual != expected:
        raise RuntimeError(f"Checksum mismatch for {partial}")
    if partial != path:
        partial.replace(path)
    return path


def install_tools(work):
    url = f"https://repo.huaweicloud.com/openharmony/os/{RELEASE}/ohos-sdk-windows_linux-public.tar.gz"
    sdk = os.environ.get("OPENHARMONY_ARCHIVE")
    archive = Path(sdk).resolve(strict=True) if sdk else CACHE / f"sdk-{SDK}.tar.gz"
    download(url, archive, "sha256", bytes.fromhex(SDK_SHA256))
    # Hvigor checks the complete public SDK, including Native and Previewer, even for ArkTS.
    packages = [f"linux/{name}-linux-x64-{SDK}-Release.zip" for name in ("ets", "js", "toolchains", "native", "previewer")]
    subprocess.run(["tar", "xzf", archive, *packages], cwd=work, check=True)
    (work / "sdk").mkdir()
    for package in packages:
        subprocess.run(["unzip", "-qo", package, "-d", f"sdk/{API}"], cwd=work, check=True)
    for name, expected in TOOLS.items():
        url = f"https://repo.harmonyos.com/npm/@ohos/{name}/-/@ohos/{name}-{HVIGOR}.tgz"
        tarball = download(url, CACHE / f"{name}-{HVIGOR}.tgz", "sha512", base64.b64decode(expected))
        dest = work / "node_modules" / "@ohos" / name
        dest.mkdir(parents=True)
        subprocess.run(["tar", "xzf", tarball, "--strip-components=1", "--no-same-owner", "-C", dest], check=True)


def stage(work):
    project = work / "project"
    source = ROOT / "apps" / "harmony"
    for part in ("AppScope", "hvigor", "entry/src"):
        shutil.copytree(source / part, project / part)
    for part in (Path("."), Path("entry")):
        for file in ("build-profile.json5", "hvigorfile.ts", "oh-package.json5"):
            shutil.copyfile(source / part / file, project / part / file)
    profile = project / "build-profile.json5"
    data = json.loads(profile.read_text())
    for product in data["app"]["products"]:
        product.update(runtimeOS="OpenHarmony", compileSdkVersion=API, compatibleSdkVersion=API, targetSdkVersion=API)
    profile.write_text(json.dumps(data, indent=2))
    module = project / "entry/src/main/module.json5"
    config = json.loads(module.read_text())
    config["module"]["deviceTypes"] = ["default", "tablet"]
    module.write_text(json.dumps(config, indent=2))
    (project / "local.properties").write_text(f"sdk.dir={work}/sdk\n")
    return project


def build(work, project):
    # The Linux package tool in 6.1.0.31 cleaned its working directory during a
    # test build. Give it a fresh empty one, separate even from the staged copy.
    runner = shutil.which("java")
    if not runner:
        raise RuntimeError("JDK required")
    wrapper = work / "bin" / "java"
    wrapper.parent.mkdir()
    wrapper.write_text("""#!/usr/bin/env bash
set -euo pipefail
for arg; do
  if [[ "$arg" == */app_packing_tool.jar ]]; then
    cd "$(mktemp -d "$HOME/pack.XXXXXXXX")"
    break
  fi
done
exec "$ASTER_JAVA_RUNNER" "$@"
""")
    wrapper.chmod(0o700)
    home = work / "home"
    home.mkdir()
    environment = dict(os.environ, OHOS_SDK_HOME=str(work / "sdk"), HOME=str(home), HVIGOR_USER_HOME=str(home),
                       NODE_PATH=str(work / "node_modules"), ASTER_JAVA_RUNNER=runner,
                       PATH=str(wrapper.parent) + os.pathsep + os.environ["PATH"])
    hvigor = work / "node_modules/@ohos/hvigor/bin/hvigor.js"
    subprocess.run(["node", hvigor, "--mode", "module", "-p", "module=entry@default",
                    "-p", "product=default", "-p", "buildMode=debug", "assembleHap", "--no-daemon"],
                   cwd=project, env=environment, check=True)
    return project / "entry/build/default/outputs/default/entry-default-unsigned.hap"


def verify(hap):
    source = json.loads((ROOT / "apps/harmony/AppScope/app.json5").read_text())["app"]
    with ZipFile(hap) as archive:
        if archive.testzip():
            raise RuntimeError("HAP content damaged")
        manifest = json.loads(archive.read("module.json"))
        app, module = manifest["app"], manifest["module"]
        if (any(app[k] != source[k] for k in ("bundleName", "versionCode", "versionName"))
                or app["compileSdkType"] != "OpenHarmony" or app["targetAPIVersion"] != API
                or app["compileSdkVersion"] != SDK or module["mainElement"] != "EntryAbility"
                or module["deviceTypes"] != ["default", "tablet"]
                or set(p["name"] for p in module["requestPermissions"]) != {"ohos.permission.INTERNET"}):
            raise RuntimeError("Unexpected generated app manifest")
        skills = module["abilities"][0]["skills"]
        if not any("ohos.want.action.viewData" in skill["actions"]
                   and any(uri.get("scheme") == "aster" and uri.get("host") == "pair"
                           for uri in skill.get("uris", [])) for skill in skills):
            raise RuntimeError("Invitation deep link missing from generated app manifest")
        bytecode = archive.read("ets/modules.abc")
        if not bytecode.startswith(b"PANDA") or not archive.read("resources.index"):
            raise RuntimeError("Ark bytecode or resource table missing")
        for component in ("Index", "Board", "ActivityCenter", "UsagePanel", "AgentDirectory", "Conversation", "QuestionPanel", "ProgressPanel", "ProjectTools", "TerminalView"):
            if f"/ets/pages/{component};".encode() not in bytecode:
                raise RuntimeError(f"Component {component} missing from Ark bytecode")
        if "pages/Index" not in json.loads(archive.read("resources/base/profile/main_pages.json"))["src"]:
            raise RuntimeError("Entry page missing")
        for media in ("aster.png", "aster_orbit.svg"):
            if not archive.read("resources/base/media/" + media):
                raise RuntimeError("Missing artwork")


def main():
    if platform.system() != "Linux" or platform.machine() != "x86_64":
        raise RuntimeError("This validator requires Linux x86_64")
    CACHE.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=OUT) as directory:
        work = Path(directory)
        install_tools(work)
        hap = build(work, stage(work))
        verify(hap)
        test_signing(work / "sdk" / str(API) / "toolchains/lib/hap-sign-tool.jar", hap)
        result = OUT / "Aster-OpenHarmony-23-unsigned.hap"
        hap.replace(result)
        print(f"PASS OpenHarmony {SDK} API {API} unsigned HAP\n{hashlib.sha256(result.read_bytes()).hexdigest()}  {result}")


if __name__ == "__main__":
    main()
