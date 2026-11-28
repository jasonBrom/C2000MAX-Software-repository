"""Build or verify the signed list consumed by NRadio's software store."""
import argparse
import base64
import hashlib
import html
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import urllib.parse
import urllib.request

ROOT = Path(__file__).resolve().parents[1]
TARGET = "aarch64_cortex-a53"
ARCHIVE = "store-v1.apk"
CATALOG_PKG = "nradio-store-catalog"
MANAGER = "luci-app-nradio-apk-manager"


def require(ok, message):
    if not ok:
        raise ValueError(message)


def validate(data):
    require(set(data) - {"manager"} == {"schema", "firmware", "architecture", "revision", "apps"}
            and data["schema"] == 1 and data["architecture"] == TARGET
            and data["firmware"] == "nradio-3.0.1", "Unsupported catalog target or schema")
    require(type(data["revision"]) is int and 0 < data["revision"] < 10**9, "Invalid revision")
    require(isinstance(data["apps"], list) and len(data["apps"]) <= 256, "Invalid app list")
    if "manager" in data:
        require(isinstance(data["manager"], str) and re.fullmatch(r"\d+\.\d+\.\d+-r\d+", data["manager"]), "Invalid manager version")
    seen = set()
    for app in data["apps"]:
        required = {"pkg", "title", "publisher", "description", "status", "version", "url", "sha256", "route", "removeNotice"}
        optional = {"author", "homepage", "logo", "assetApi", "githubPath", "maintenanceReason", "migrationSource"}
        require(required <= app.keys() <= required | optional, f"Unexpected or missing fields: {app.keys()}")
        for k, v in app.items():
            require(isinstance(v, str) and 0 < len(v) <= 1024 and all(ord(c) >= 32 for c in v), k)
        pkg = app["pkg"]
        if "migrationSource" in app:
            require(app["migrationSource"].strip() and app.get("author", "").strip(),
                    f"{pkg}: a compatibility port needs its source and original author")
        require(app["removeNotice"].strip(), f"{pkg}: describe what uninstall removes or keeps")
        require(re.fullmatch(r"luci-app-[a-z0-9][a-z0-9+.-]{0,100}", pkg)
                and pkg != "luci-app-nradio-apk-manager" and pkg not in seen, f"Invalid/duplicate package {pkg}")
        seen.add(pkg)
        require(re.fullmatch(r"[0-9][A-Za-z0-9.+_~-]{0,95}", app["version"]), f"{pkg}: version")
        require(re.fullmatch("[0-9a-f]{64}", app["sha256"]), f"{pkg}: sha256")
        require(re.fullmatch(r"(admin|nradioadv)(/[A-Za-z0-9_+-]+)+", app["route"]), f"{pkg}: route")
        require(app["status"] in {"active", "maintenance"} and
                (app["status"] != "maintenance" or app.get("maintenanceReason")), f"{pkg}: maintenance state")
        if "logo" in app:
            require(re.fullmatch(r"/luci-static/nrpackages/[a-z0-9-]+\.png", app["logo"]), f"{pkg}: logo")
        if "githubPath" in app:
            path = app["githubPath"]
            require(re.fullmatch(r"([a-zA-Z0-9_.-]+/){3}[a-zA-Z0-9_+./~-]+", path)
                    and ".." not in path and "//" not in path, f"{pkg}: githubPath")
        for field in ("url", "assetApi", "homepage"):
            if field in app:
                u = urllib.parse.urlsplit(app[field])
                require(u.scheme == "https" and u.hostname and not u.username and not u.password
                        and not u.fragment and not any(c.isspace() or c in '<>\\' for c in app[field]), f"{pkg}: {field}")


def apk_records(apk, index):
    out = subprocess.check_output([apk, "adbdump", index], text=True)
    receipts = {}
    for block in out.split("  - name: ")[1:]:
        name, *lines = block.splitlines()
        fields = dict(line[4:].split(": ", 1) for line in lines if re.match(r"^    [a-z-]+: ", line))
        require(fields["arch"] in (TARGET, "noarch", "all") and re.fullmatch("[0-9a-f]{64}", fields["hashes"]),
                f"{name}: wrong architecture or truncated index hash")
        require(name not in receipts, f"Duplicate index record {name}")
        receipts[name] = (fields["version"], "Q1" + base64.b64encode(bytes.fromhex(fields["hashes"])[:20]).decode())
    return receipts


def manager_entry(data):
    version = data.get("manager")
    if not version:
        return None
    directory = Path("packages") / data["firmware"] / TARGET / "apk-manager" / version
    release = json.loads((ROOT / directory / "release.json").read_bytes())
    require(release["package"] == MANAGER and release["signingKey"] == "inst-apk-manager-public.pem", "Invalid manager release")
    filename = f"{MANAGER}-{version}.apk"
    tag = "apk-manager-" + version
    project = "jasonBrom/C2000MAX-Software-repository"
    return dict(pkg=MANAGER, title="软件包管理", version=version, status="active", publisher="inst.",
                description="软件商店与 APK 管理器", route="nradioadv/system/nrpackages", sha256=release["sha256"],
                url=f"https://github.com/{project}/releases/download/{tag}/{filename}",
                githubPath=f"{project}/{tag}/{directory.as_posix()}/{filename}")


def resolved(data, receipts, manager):
    entries = [*data["apps"], *([manager] if manager else [])]
    require(receipts.keys() == {a["pkg"] for a in entries}, "Index packages differ from the list")
    result = dict(data, apps=[])
    for app in entries:
        version, identity = receipts[app["pkg"]]
        require(version == app["version"], f"{app['pkg']}: version mismatch")
        record = dict(app, identity=identity)
        if app is manager:
            result["manager"] = record
        else:
            result["apps"].append(record)
    return result


def public_list(data):
    def cell(value):
        return html.escape(value).replace("|", "&#124;").replace("[", "&#91;").replace("]", "&#93;")

    lines = ["# 软件商店应用列表", "",
             f"C2000MAX 原厂 3.0.1 · 清单修订 {data['revision']} · {len(data['apps'])} 个应用", "",
             "| 应用 | APK 包名 | 版本 | 作者 | 发布者 | 状态 |", "| --- | --- | --- | --- | --- | --- |"]
    for app in data["apps"]:
        status = "已上架" if app["status"] == "active" else "维护中 · " + cell(app["maintenanceReason"])
        title = cell(app["title"])
        if app.get("migrationSource"):
            status += " · 兼容迁移"
        if app.get("homepage"):
            target = app["homepage"].replace("|", "%7C")
            title = f"[{title}](<{target}>)"
        lines.append(f"| {title} | `{app['pkg']}` | {cell(app['version'])} | {cell(app.get('author', '—'))} | {cell(app['publisher'])} | {status} |")
    check_label = "检查更新" if data.get("manager") else "刷新应用列表"
    if data.get("manager"):
        lines.extend(["", f"软件包管理器稳定版为 {data['manager']}。"])
    lines.extend(["", f"在管理器的「软件商店」点击「{check_label}」即可同步。维护者在清单中添加、更新或下架应用后，重新签署清单并提交。",
                  "", "[编辑应用清单](apps.json) · [上架与维护说明](../docs/store.md)", ""])
    return "\n".join(lines)


def fetch_archive(app, dest, archives):
    filename = f"{app['pkg']}-{app['version']}.apk"
    candidates = [p / filename for p in archives]
    candidates.extend((ROOT / "packages/nradio-3.0.1" / TARGET).glob(f"*/{app['version']}/{filename}"))
    target = dest / filename
    existing = next((p for p in candidates if p.is_file()), None)
    if existing:
        shutil.copyfile(existing, target)
    else:
        try:
            response = urllib.request.urlopen(app["url"], timeout=120)
        except OSError:
            if "assetApi" not in app:
                raise
            req = urllib.request.Request(app["assetApi"], headers={"Accept": "application/octet-stream"})
            response = urllib.request.urlopen(req, timeout=120)
        with response, target.open("wb") as stream:
            shutil.copyfileobj(response, stream)
    require(hashlib.sha256(target.read_bytes()).hexdigest() == app["sha256"], f"{filename}: SHA-256 mismatch")
    return target


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manifest", type=Path, default=ROOT / "catalog/apps.json")
    parser.add_argument("--check-entry", type=Path, help="validate one proposed application without a signing key")
    parser.add_argument("--apk", default="apk")
    parser.add_argument("--build", metavar="PRIVATE_KEY", type=Path)
    parser.add_argument("--archives", action="append", type=Path, default=[])
    parser.add_argument("--base", help="git revision used to check version progression")
    args = parser.parse_args()
    data = json.loads(args.manifest.read_text(encoding="utf8"))
    if args.check_entry:
        entry = json.loads(args.check_entry.read_text(encoding="utf8"))
        require(isinstance(entry, dict) and entry.get("pkg") == args.check_entry.stem,
                "Name the proposal <APK package name>.json")
        previous = next((app for app in data["apps"] if app["pkg"] == entry["pkg"]), None)
        validate(dict(data, apps=[app for app in data["apps"] if app is not previous] + [entry]))
        if previous and entry["version"] == previous["version"]:
            require(entry["sha256"] == previous["sha256"], "Changed APK needs a new package version")
        print(f"Validated proposed entry {entry['pkg']}")
        return
    validate(data)
    if "manager" in data and args.manifest.resolve() == ROOT / "catalog/apps.json":
        stable = json.loads((ROOT / "catalog/stable.json").read_bytes())["apps"]
        require(any(a["id"] == "apk-manager" and a["version"] == data["manager"] and
                    a["firmware"] == data["firmware"] and a["architecture"] == TARGET for a in stable),
                "Store manager version differs from stable.json")
    if args.base:
        ref = args.base + ":catalog/apps.json"
        if not subprocess.run(["git", "cat-file", "-e", ref], cwd=ROOT, stderr=subprocess.DEVNULL).returncode:
            old = json.loads(subprocess.check_output(["git", "show", ref], cwd=ROOT))
            require(data == old or data["revision"] > old["revision"], "Increase revision for catalog changes")
            published = {(a["pkg"], a["version"]): a["sha256"] for a in old["apps"]}
            for app in data["apps"]:
                digest = published.get((app["pkg"], app["version"]), app["sha256"])
                require(digest == app["sha256"], f"{app['pkg']}: changed APK needs a new package version")
    artifact = args.manifest.parent / ARCHIVE
    listing = args.manifest.parent / "README.md"
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        keys = work / "keys"
        keys.mkdir()
        shutil.copyfile(ROOT / "keys/inst-apk-manager-public.pem", keys / "store.pem")
        apk = [args.apk, "--keys-dir", str(keys)]
        files = work / "files"
        files.mkdir()
        version = str(data["revision"]) + "-r0"
        manager = manager_entry(data)
        if args.build:
            archives = [fetch_archive(a, work, args.archives) for a in data["apps"]]
            if manager:
                archive = fetch_archive(manager, work, args.archives)
                subprocess.run([*apk, "verify", archive], check=True)
                archives.append(archive)
            index = files / "packages.adb"
            subprocess.run([*apk, "--allow-untrusted", "mkndx", "--hash", "sha256", "--sign-key", args.build,
                            "-o", index, *archives], check=True)
            runtime = resolved(data, apk_records(args.apk, index), manager)
            (files / "apps.json").write_text(json.dumps(runtime, ensure_ascii=False, indent=2) + "\n", encoding="utf8")
            candidate = work / ARCHIVE
            subprocess.run([*apk, "mkpkg", "--sign-key", args.build, "-I", "name:" + CATALOG_PKG,
                            "-I", "version:" + version, "-I", "arch:noarch", "-F", files, "-o", candidate], check=True)
        else:
            candidate = artifact
        subprocess.run([*apk, "verify", candidate], check=True)
        info = subprocess.check_output([args.apk, "adbdump", candidate], text=True)
        require(f"  name: {CATALOG_PKG}\n" in info and f"  version: {version}\n" in info, "Wrong catalog package")
        extracted = work / "verify"
        extracted.mkdir()
        subprocess.run([*apk, "extract", "--destination", extracted, candidate], check=True)
        require({p.name for p in extracted.iterdir()} == {"apps.json", "packages.adb"}, "Unexpected archive layout")
        index = extracted / "packages.adb"
        subprocess.run([*apk, "verify", index], check=True)
        require(resolved(data, apk_records(args.apk, index), manager) == json.loads((extracted / "apps.json").read_bytes()),
                "Signed catalog differs from apps.json")
        if args.build:
            pending = artifact.with_suffix(".tmp")
            shutil.copyfile(candidate, pending)
            pending.replace(artifact)
            listing.write_bytes(public_list(data).encode())
        else:
            require(listing.read_bytes() == public_list(data).encode(), "Regenerate catalog/README.md")
    print(f"Verified store revision {data['revision']} ({len(data['apps'])} apps)")


if __name__ == "__main__":
    main()
