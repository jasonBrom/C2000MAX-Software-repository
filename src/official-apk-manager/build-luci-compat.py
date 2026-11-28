"""Package missing legacy LuCI helpers for the original C2000MAX 3.0.1 Lua runtime."""
import argparse
import os
import shutil
import subprocess
import tempfile
from pathlib import Path

STOCK = "26.323.35969~aed35fe-r1"
VERSION = "26.323.35969~aed35fe-r2"
FILES = {
    "luci-lua-runtime/luasrc/xml.lua": "xml.lua",
    "luci-compat/luasrc/view/cbi/dropdown.htm": "view/cbi/dropdown.htm",
    "luci-compat/luasrc/view/cbi/ipaddr.htm": "view/cbi/ipaddr.htm",
}

def build(sdk, modules, dest, key):
    dest.mkdir(parents=True, exist_ok=True)
    apk = sdk / "staging_dir/host/bin/apk"
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "root"
        for source, target in FILES.items():
            path = root / "usr/lib/lua/luci" / target
            path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(modules / source, path)
            path.chmod(0o644)
        verify = Path(tmp) / "check"
        verify.write_text("""#!/bin/sh
set -eu
test "$(cat /tmp/sysinfo/board_name)" = HCMT7987-SNSD
grep -Fxq "DISTRIB_REVISION='3.0.1.n0.c0'" /etc/openwrt_release
""")
        archive = dest / f"luci-compat-{VERSION}.apk"
        deps = (f"luci-base={STOCK} luci-mod-nradio-v3={STOCK} libuci-lua lua luci-lib-nixio "
                "luci-lib-jsonc !luci-lib-base !luci-lua-runtime")
        cmd = [apk, "mkpkg", "--files", root, "--output", archive, "--sign-key", key]
        for field in ("name:luci-compat", f"version:{VERSION}", "arch:aarch64_cortex-a53",
                      "license:Apache-2.0", "description:Legacy LuCI compatibility for the native C2000MAX 3.0.1 Lua dispatcher and CBI",
                      f"depends:{deps}", "replaces:luci-lua-runtime"):
            cmd.extend(("--info", field))
        for phase in ("pre-install", "pre-upgrade"):
            cmd.extend(("--script", f"{phase}:{verify}"))
        subprocess.run(cmd, check=True)
    public = dest / "inst-apk-manager-public.pem"
    subprocess.run(["openssl", "pkey", "-in", key, "-pubout", "-out", public], check=True)
    index = dest / "packages.adb"
    subprocess.run([apk, "--keys-dir", dest, "mkndx", "--sign-key", key, "--output", index, archive], check=True)
    subprocess.run([apk, "--keys-dir", dest, "verify", archive, index], check=True)

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    for argument in ("sdk", "luci_modules", "output", "sign_key"):
        parser.add_argument(argument, type=Path)
    opt = parser.parse_args()
    if os.geteuid() != 0:
        parser.error("use fakeroot for root-owned APK entries")
    build(*(p.resolve() for p in (opt.sdk, opt.luci_modules, opt.output, opt.sign_key)))
