"""Generate or verify the stable catalog from immutable version directories."""
import argparse
import hashlib
import json
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
RELEASES = "https://github.com/jasonBrom/C2000MAX-Software-repository/releases/download"
VERSION = re.compile(r"(0|[1-9]\d*)\.(0|[1-9]\d*)\.(0|[1-9]\d*)-r(0|[1-9]\d*)")


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


def catalog(apk):
    latest, sums, all_files = {}, [], set()
    for meta in sorted((ROOT / "packages").glob("*/*/*/*/release.json")):
        firmware, arch, app, version = meta.parent.relative_to(ROOT / "packages").parts
        row = read(meta)
        match = VERSION.fullmatch(version)
        if not match or not re.fullmatch(r"[a-z0-9-]+", app):
            raise ValueError(f"Invalid release path: {meta}")
        name = row["package"]
        if not re.fullmatch(r"[a-z0-9][a-z0-9+.-]*", name):
            raise ValueError(f"Invalid package name: {name}")
        filename = f"{name}-{version}.apk"
        path = meta.parent / filename
        digest = hashlib.sha256(path.read_bytes()).hexdigest()
        if digest != row["sha256"]:
            raise ValueError(f"SHA-256 mismatch: {path}")
        key = ROOT / "keys" / row["signingKey"]
        if key.parent != ROOT / "keys" or key.suffix != ".pem" or not key.is_file():
            raise ValueError(f"Unknown signing key: {key}")
        if apk:
            with tempfile.TemporaryDirectory() as trust:
                shutil.copyfile(key, Path(trust) / key.name)
                subprocess.run([apk, "--keys-dir", trust, "verify", path], check=True)
            header = subprocess.check_output([apk, "adbdump", path]).decode("utf-8").split("paths:",1)[0]
            for field, value in (("name", name), ("version", version), ("arch", arch)):
                if f"  {field}: {value}" not in header.splitlines():
                    raise ValueError(f"{path}: APK {field} does not match manifest")
        all_files.add(path)
        sums.append(f"{digest}  {path.relative_to(ROOT).as_posix()}")
        tag = f"{app}-{version}"
        entry = dict(id=app, title=row["title"], package=name, version=version, firmware=firmware,
                     architecture=arch, tag=tag, path=path.relative_to(ROOT).as_posix(),
                     url=f"{RELEASES}/{tag}/{filename}", sha256=digest, signingKey="keys/"+key.name)
        key_tuple = firmware, arch, app
        order = tuple(map(int, match.groups()))
        if key_tuple not in latest or latest[key_tuple][0] < order:
            latest[key_tuple] = order, entry
    if not latest or set((ROOT / "packages").rglob("*.apk")) != all_files:
        raise ValueError("Missing release metadata or unregistered APK")
    for key in sorted((ROOT / "keys").glob("*.pem")):
        sums.append(f"{hashlib.sha256(key.read_bytes()).hexdigest()}  keys/{key.name}")
    return {"schema": 1, "channel": "stable", "apps": [latest[k][1] for k in sorted(latest)]}, sums


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--write", action="store_true", help="regenerate catalog and SHA256SUMS")
    parser.add_argument("--apk", help="also check signatures and metadata using an apk-tools v3 executable")
    parser.add_argument("--base", help="reject edits/deletions of previously published packages and keys")
    args = parser.parse_args()
    if args.base:
        changed = subprocess.check_output(["git", "diff", "--no-renames", "--diff-filter=MDT", "--name-only",
                                           args.base, "HEAD", "--", "packages", "keys"], cwd=ROOT, text=True)
        if changed:
            raise SystemExit("Previously published artifacts changed:\n"+changed)
    index, sums = catalog(args.apk)
    outputs = {"catalog/stable.json": json.dumps(index, ensure_ascii=False, indent=2)+"\n",
               "SHA256SUMS": "\n".join(sums)+"\n"}
    for filename, content in outputs.items():
        path = ROOT / filename
        if args.write:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(content.encode("utf-8"))
        elif path.read_bytes() != content.encode("utf-8"):
            raise SystemExit(f"{filename} is outdated; run tools/catalog.py --write")
    print(f"Verified {len(sums)} archives and public keys")


if __name__ == "__main__":
    main()
