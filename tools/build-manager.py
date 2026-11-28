"""Build the manager under fakeroot using this repository's pinned inputs."""
import argparse
import hashlib
import json
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import urllib.request

ROOT = Path(__file__).resolve().parents[1]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("sdk", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sign-key", type=Path, required=True)
    parser.add_argument("--openclash", type=Path, help="use a local copy of the upstream release APK")
    args = parser.parse_args()
    source = ROOT / "src/official-apk-manager"
    apps = json.loads((source / "files/store.json").read_text(encoding="utf-8"))
    with tempfile.TemporaryDirectory() as directory:
        inputs = Path(directory) / "inputs"
        shutil.copytree(ROOT / "build-inputs", inputs)
        dual = inputs / "nradio-3.0.1"
        dual.mkdir()
        shutil.copyfile(ROOT / "keys/inst-dual-pdu-public.pem", dual / "inst-dual-pdu-public.pem")
        for app in apps:
            filename = app["pkg"]+"-"+app["version"]+".apk"
            if app.get("bundled"):
                matches = list((ROOT / "packages/nradio-3.0.1/aarch64_cortex-a53").glob("*/"+app["version"]+"/"+filename))
                if len(matches) != 1:
                    raise ValueError(f"Expected one release of {filename}")
                apk = dual / filename
                shutil.copyfile(matches[0], apk)
            else:
                apk = inputs / "nradio-3.0.1-openclash" / filename
                if args.openclash:
                    shutil.copyfile(args.openclash, apk)
                else:
                    with urllib.request.urlopen(app["url"],timeout=120) as response, apk.open("wb") as dest:
                        shutil.copyfileobj(response,dest)
            if hashlib.sha256(apk.read_bytes()).hexdigest() != app["sha256"]:
                raise ValueError(f"Checksum mismatch for {filename}")
        subprocess.run([sys.executable, source / "build.py", args.sdk.resolve(), args.output.resolve(),
                        "--sign-key", args.sign_key.resolve(), "--release-inputs", inputs], check=True)


if __name__ == "__main__":
    main()
