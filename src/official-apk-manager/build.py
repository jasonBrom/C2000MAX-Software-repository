"""Build the NRadio 3.0.1 LuCI package using the OpenWrt APK v3 toolchain."""
import argparse
import base64
import hashlib
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

NAME = "luci-app-nradio-apk-manager"
VERSION = "1.9.10-r1"
FILES = Path(__file__).resolve().parent / "files"


def build(sdk, output, key, adblock=False, kernel_feed=None, luci_feed=None, releases=None):
    name = "luci-app-nradio-adblock-fast" if adblock else NAME
    version = "1.0.1-r1" if adblock else VERSION
    libdir = "nradio-adblock" if adblock else "nradio-apk"
    state = "nradio-adblock-card" if adblock else "nradio-apk-manager"
    module = "nradblock" if adblock else "nrpackages"
    titles = ("AdBlock Fast", "AdBlock Fast") if adblock else ("软件包管理", "Package Manager")
    descriptions = (("管理广告过滤服务及订阅规则。", "Manage the DNS blocklist service and its subscriptions.") if adblock
                    else ("选择软件源，搜索和管理路由器上的软件包。", "Search APK repositories and manage installed packages."))
    dependencies = "appcenter kpcpe_icon-C2000-MAX luci-base luci-lib-nixio libuci-lua busybox"
    dependencies += " luci-app-adblock-fast" if adblock else " apk-mbedtls luci-lib-jsonc flock curl jsonfilter"
    with tempfile.TemporaryDirectory() as temp:
        stage = Path(temp) / "root"
        files = {
            "controller.lua": "usr/lib/lua/luci/controller/nradio_adv/nrpackages.lua",
            "view.htm": "usr/lib/lua/luci/view/nrpackages.htm",
            "page.js": "www/luci-static/nrpackages/page.js",
            "downloads.js": "www/luci-static/nrpackages/downloads.js",
            "daisyui.css": "www/luci-static/nrpackages/daisyui.css",
            "ui-licenses.txt": "usr/share/doc/nradio-apk-manager/ui-licenses.txt",
            "cloudflare.png": "www/luci-static/nrpackages/cloudflare.png",
            "edgeone.png": "www/luci-static/nrpackages/edgeone.png",
            "cdn.lua": "usr/lib/lua/luci/model/nradio_store_cdn.lua",
            "clash-core": "usr/libexec/nradio-apk/clash-core",
            "progress.sh": "usr/libexec/nradio-apk/progress.sh",
            "nr-edgeone": "www/cgi-bin/nr-edgeone",
            "transaction": "usr/libexec/nradio-apk/transaction",
            "refresh": "usr/libexec/nradio-apk/refresh",
            "apk": "usr/libexec/nradio-apk/apk",
            "catalog": "usr/libexec/nradio-apk/catalog",
            "store-package": "usr/libexec/nradio-apk/store-package",
            "store-sync": "usr/libexec/nradio-apk/store-sync",
            "store-list.lua": "usr/lib/lua/luci/model/nradio_store_list.lua",
            "store-hook": "etc/apk/commit_hooks.d/90-nradio-apps",
            "store.json": "usr/share/nradio-apk/store/apps.json",
            "store-model.lua": "usr/lib/lua/luci/model/nradio_apk_store.lua",
            "app-index.lua": "usr/lib/lua/luci/model/nradio_apk_index.lua",
            "sync-apps": "usr/libexec/nradio-apk/sync-apps",
            "native-store.js": "www/luci-static/nrpackages/native-store.js",
            "openclash.png": "www/luci-static/nrpackages/openclash.png",
            "native-store.htm": "usr/lib/lua/luci/view/nrpackages-native-store.htm",
            "clash-nav.htm": "usr/lib/lua/luci/view/nrpackages-clash-nav.htm",
            "39.list": "usr/share/nradio-apk/39.list",
            "immortalwrt-25.12.pem": "usr/share/nradio-apk/keys39/immortalwrt-25.12.pem",
            "icon.png": "www/luci-static/nradio/images/icon/nrpackages.png",
        }
        if adblock:
            files = {"adblock.lua": "usr/lib/lua/luci/controller/nradio_adv/nradblock.lua",
                     "adblock.htm": "usr/lib/lua/luci/view/nradblock.htm",
                     "adblock-rules.lua": "usr/lib/lua/luci/model/cbi/nradblock-rules.lua",
                     "catalog": "usr/libexec/nradio-adblock/catalog"}
        for source, target in files.items():
            dest = stage / target
            dest.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(FILES / source, dest)
            if source in {"view.htm", "clash-nav.htm", "native-store.htm"}:
                dest.write_text(dest.read_text().replace("@APK_VERSION@", version))
            if source == "catalog":
                data = dest.read_text()
                for tag, value in {"APK_VERSION": version, "PACKAGE": name, "STATE": state, "LIBDIR": libdir,
                                   "DESCRIPTION": descriptions[0], "ICON": "app_default.png" if adblock else "nrpackages.png"}.items():
                    data = data.replace(f"@{tag}@", value)
                dest.write_text(data)
            dest.chmod(0o755 if source in {"transaction", "clash-core", "nr-edgeone", "apk", "catalog", "refresh", "store-package", "store-sync", "store-hook", "sync-apps"} else 0o644)
        if not adblock:
            releases = (releases or FILES.parent.parent / "output").resolve()
            signer = subprocess.check_output(["openssl", "pkey", "-in", key, "-pubout"])
            kmods = [f"{pkg}-6.12.94-r3011.apk" for pkg in
                     ("kmod-inet-diag", "kmod-nradio-nft-runtime", "kmod-nft-tproxy")]
            for folder, feed, archives in (
                ("modules", kernel_feed or releases / "nradio-3.0.1-kmods", kmods),
                ("compat", luci_feed or releases / "nradio-3.0.1-luci-compat", ["luci-compat-26.323.35969~aed35fe-r2.apk"]),
            ):
                dest = stage / "usr/share/nradio-apk" / folder
                dest.mkdir(parents=True)
                public = feed / "inst-apk-manager-public.pem"
                if public.read_bytes() != signer:
                    raise ValueError(f"{folder} feed signer differs from package signer")
                for name_in_feed in ["packages.adb", *archives]:
                    path = feed / name_in_feed
                    subprocess.run([sdk / "staging_dir/host/bin/apk", "--keys-dir", feed, "verify", path], check=True)
                    shutil.copyfile(path, dest / name_in_feed)
                if folder == "modules":
                    shutil.copyfile(public, dest / public.name)
            feed = releases / "nradio-3.0.1-openclash"
            if (feed / "inst-apk-manager-public.pem").read_bytes() != signer:
                raise ValueError("Store index signer differs from package signer")
            apktool = sdk / "staging_dir/host/bin/apk"
            index = feed / "packages.adb"
            subprocess.run([apktool, "--keys-dir", feed, "verify", index], check=True)
            store = stage / "usr/share/nradio-apk/store"
            bundled = store / "bundled"
            bundled.mkdir()
            # Fetch checks the upstream APK against the original signed OpenWrt
            # index. The original binary is then included in the signed local feed.
            upstream = releases / "nradio-3.0.1-store-deps"
            ipfile = bundled / "ip-full-6.18.0-r2.apk"
            subprocess.run([apktool, "--no-network", "--repositories-file", "/dev/null", "--arch", "aarch64_cortex-a53",
                            "--keys-dir", upstream, "-X", upstream / "packages.adb", "fetch", "-o", bundled, "ip-full"],check=True)
            if hashlib.sha256(ipfile.read_bytes()).hexdigest() != "d9dd68c39d294d59050f8bafad581e4acc40eb38412c1fac6e067b7c2b4dba86":
                raise ValueError("Unexpected OpenWrt ip-full archive")
            # Stock apk also checks individual archives during commit. Add a signature
            # to the verified OpenWrt package without altering its payload.
            subprocess.run([apktool, "--allow-untrusted", "adbsign", "--sign-key", key, ipfile], check=True)
            catalog = json.loads((FILES / "store.json").read_text())
            dual_feed = releases / "nradio-3.0.1"
            trust = bundled / "keys"
            trust.mkdir()
            for public in (dual_feed / "inst-dual-pdu-public.pem", feed / "inst-apk-manager-public.pem"):
                shutil.copyfile(public,trust / public.name)
            for app in catalog:
                if app.get("bundled"):
                    path = dual_feed / f"{app['pkg']}-{app['version']}.apk"
                    subprocess.run([apktool, "--keys-dir", dual_feed, "verify", path], check=True)
                    shutil.copyfile(path,bundled / path.name)
            subprocess.run([apktool, "--keys-dir", trust, "verify", ipfile], check=True)
            subprocess.run([apktool, "--keys-dir", trust, "mkndx", "--hash", "sha256-160", "--sign-key", key,
                            "-o", bundled / "packages.adb", *sorted(bundled.glob("*.apk"))],check=True)
            subprocess.run([apktool, "--keys-dir", feed, "verify", bundled / "packages.adb"],check=True)
            shutil.copyfile(FILES.parent.parent / "official-dual-pdu/files/icon.png", stage / "www/luci-static/nrpackages/dual-pdu.png")
            shutil.copyfile(FILES.parent.parent / "official-uugamebooster/files/icon.png", stage / "www/luci-static/nrpackages/uu-gamebooster.png")
            for app in catalog:
                filename = f"{app['pkg']}-{app['version']}.apk"
                directory = bundled if app.get("bundled") else feed
                metadata = subprocess.check_output([apktool, "adbdump", directory / "packages.adb"], text=True)
                digest = hashlib.sha256((directory / filename).read_bytes()).hexdigest()
                ident = base64.b64decode(app["identity"][2:], validate=True).hex()
                record = next((r for r in metadata.split("  - name: ")[1:] if r.splitlines()[0]==app["pkg"]), "")
                if digest!=app["sha256"] or f"    version: {app['version']}\n" not in record or f"    hashes: {ident}" not in record:
                    raise ValueError(f"Invalid store metadata for {filename}")
            shutil.copyfile(index,stage / "usr/share/nradio-apk/store/packages.adb")
        translations = stage / "usr/lib/lua/luci/i18n"
        translations.mkdir(parents=True)
        for lang, title, desc in zip(("zh-cn","en"), titles, descriptions):
            po = Path(temp) / (lang + ".po")
            po.write_text(f'msgid "AppcenterKey_{name}"\nmsgstr "{title}"\n\n'
                          f'msgid "AppcenterDes_{name}"\nmsgstr "{desc}"\n', encoding="utf-8")
            subprocess.run([sdk / "staging_dir/hostpkg/bin/po2lmo", po,
                            translations / f"{module}.{lang}.lmo"], check=True)
        apk = sdk / "staging_dir/host/bin/apk"
        artifact = Path(temp) / (name + "-" + version + ".apk")
        args = [apk, "mkpkg", "--files", stage, "--output", artifact, "--sign-key", key]
        for field in [f"name:{name}", f"version:{version}", "arch:aarch64_cortex-a53",
                      f"description:{titles[0]} · 鲲鹏官方 3.0.1", "maintainer:inst.", f"depends:{dependencies}"]:
            args += ["--info", field]
        for hook, script in [("pre-install","pre-install"), ("post-install","post-install"),
                             ("post-upgrade","post-install"), ("post-deinstall","post-deinstall")]:
            path = FILES / script
            if adblock and script != "pre-install":
                path = Path(temp) / script
                cache = ("luci.controller.nradio_adv." + module).encode().hex().upper()
                body = "#!/bin/sh\nrm -f /tmp/luci-indexcache /tmp/luci-modulecache/" + cache + "\n"
                if script == "post-install":
                    body += "/usr/libexec/nradio-adblock/catalog </dev/null >/dev/null 2>&1 &\n"
                else:
                    body += "rm -rf /tmp/nradio-adblock-card\nrm -f /tmp/appcenter/luci/nradioadv.system.nradblock\n"
                path.write_text(body + "exit 0\n")
            args += ["--script", f"{hook}:{path}"]
        if not adblock:
            args += ["--script", f"pre-deinstall:{FILES / 'pre-deinstall'}"]
        subprocess.run(args, check=True)
        output.mkdir(parents=True, exist_ok=True)
        shutil.copyfile(artifact, output / artifact.name)
        print(output / artifact.name)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("sdk", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--sign-key", type=Path, required=True)
    parser.add_argument("--adblock", action="store_true", help="build the native AdBlock Fast app-store entry")
    parser.add_argument("--kernel-feed", type=Path, help="signed NRadio 3.0.1 kernel repository")
    parser.add_argument("--luci-feed", type=Path, help="signed NRadio 3.0.1 LuCI compatibility repository")
    parser.add_argument("--release-inputs", type=Path, help="directory containing verified nradio-3.0.1 release inputs")
    opt = parser.parse_args()
    if os.geteuid() != 0:
        parser.error("use fakeroot to create root-owned package entries")
    build(opt.sdk.resolve(), opt.output.resolve(), opt.sign_key.resolve(), opt.adblock, opt.kernel_feed, opt.luci_feed, opt.release_inputs)
