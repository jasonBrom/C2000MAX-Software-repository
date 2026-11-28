"""Build the stock 2.3.9 IPK or a signed stock 3.0.1 APK."""
import argparse, gzip, io, ipaddress, os, pathlib, re, shutil, struct, subprocess, tarfile, tempfile, hashlib
P=pathlib.Path(__file__).resolve().parent
ap=argparse.ArgumentParser()
ap.add_argument("sdk",type=pathlib.Path); ap.add_argument("output",type=pathlib.Path)
ap.add_argument("--sign-key", type=pathlib.Path, help="APK signing key (PEM)")
args=ap.parse_args(); S=args.sdk.resolve()
apk_build = args.output.suffix == ".apk"
if args.output.suffix not in {".ipk", ".apk"}:
    ap.error("output must end in .ipk or .apk")
if apk_build and (not args.sign_key or not args.sign_key.is_file()):
    ap.error("an APK requires --sign-key")
if apk_build and os.geteuid() != 0:
    ap.error("run the APK build under fakeroot for root-owned archive entries")
if not apk_build and args.sign_key:
    ap.error("--sign-key applies to APK packages")
apk_version = "1.7.2-r1"
display_version = apk_version.partition("-")[0] if apk_build else "1.5.0"
cc=next(S.glob("staging_dir/toolchain-aarch64*/bin/aarch64-openwrt-linux-musl-gcc"))
def groups(target):
    base=S/"package/custom/dual-pdp-smart/data"; db=(base/"ipdb-20261101.bin").read_bytes()
    shutil.copyfile(base/"SOURCE.txt",target/"SOURCE.txt")
    wanted={(1,int.from_bytes(s.encode(),"big")):s for s in ("CN","HK","JP","TW")}
    wanted[2,13335]="AS13335"
    found=set()
    for offset in range(12,len(db)-19,20):
        kind,key,pos,n4,n6=struct.unpack_from(">5I",db,offset)
        if (kind,key) not in wanted: continue
        label=wanted[kind,key]; found.add(label)
        for fam,n,width,addr in [(4,n4,4,ipaddress.IPv4Address),(6,n6,16,ipaddress.IPv6Address)]:
            name=f"npdu{fam}_{label}"; lines=[]
            for _ in range(n):
                first=addr(db[pos:pos+width]); pos+=width
                last=addr(db[pos:pos+width]); pos+=width
                lines += [f"add {name} {net}\n" for net in ipaddress.summarize_address_range(first,last)]
            assert len(lines)<131072
            (target/(name+".gz")).write_bytes(gzip.compress("".join(lines).encode(),mtime=0))
        if len(found)==len(wanted):break
    assert len(found)==len(wanted)
def pack(root):
    buf=io.BytesIO()
    with tarfile.open(fileobj=buf,mode="w",format=tarfile.GNU_FORMAT) as t:
        for f in sorted(root.rglob("*")):
            a=t.gettarinfo(str(f),"./"+str(f.relative_to(root)));a.mtime=0;a.uid=a.gid=0;a.uname=a.gname="root"
            if f.is_symlink() or f.is_dir():t.addfile(a)
            else:
                with f.open("rb") as b:t.addfile(a,b)
    return gzip.compress(buf.getvalue(),compresslevel=9,mtime=0)
with tempfile.TemporaryDirectory() as d:
    t=pathlib.Path(d); root=t/"root"; ctl=t/"control"; outer=t/"outer"
    lib=root/"usr/lib/nradio-pdu"; lib.mkdir(parents=True);ctl.mkdir();outer.mkdir()
    subprocess.run([cc,"-std=c11","-Os","-Wall","-Wextra","-Werror","-fstack-protector-strong","-Wl,-z,relro,-z,now","-s","-o",lib/"npdu",P/"src/npdu.c"],check=True)
    target=next(S.glob("staging_dir/target-aarch64*/usr/include/libnetfilter_conntrack")).parent.parent
    subprocess.run([cc,"-Os","-Wall","-Wextra","-Werror","-s","-I"+str(target/"include"),"-L"+str(target/"lib"),"-Wl,-rpath-link,"+str(target/"lib"),"-o",lib/"dnssets",P/"src/dnssets.c","-lpcap","-lmnl"],check=True)
    subprocess.run([cc,"-Os","-Wall","-Wextra","-Werror","-s","-I"+str(target/"include"),"-L"+str(target/"lib"),"-Wl,-rpath-link,"+str(target/"lib"),"-o",lib/"ct-clean",P/"src/conntrack.c","-lnetfilter_conntrack","-llua","-lm"],check=True)
    subprocess.run([cc,"-Os","-Wall","-Wextra","-Werror","-s","-I"+str(target/"include"),"-L"+str(target/"lib"),"-Wl,-rpath-link,"+str(target/"lib"),"-o",lib/"topology",P/"src/topology.c","-lnetfilter_conntrack","-ljson-c"],check=True)
    dests={"control":"usr/lib/nradio-pdu/control","firewall":"usr/lib/nradio-pdu/firewall","default.rules":"usr/lib/nradio-pdu/default.rules","include":"usr/lib/nradio-pdu/include","init":"etc/init.d/nradio-pdu","hotplug":"etc/hotplug.d/iface/98-nradio-pdu","controller.lua":"usr/lib/lua/luci/controller/nradio_adv/nrdual.lua","view.htm":"usr/lib/lua/luci/view/nrdual.htm"}
    scripts = ("topology.js", "rule-editor.js", "privacy.js", "page.js")
    dests.update({f:"www/luci-static/nradio-dual-pdu/"+f for f in ("view.css", *scripts)})
    dests["usb-setup"]="usr/lib/nradio-pdu/usb-setup"
    for name in ("dns.lua","lan4.lua","settings.lua","public-ips.lua","lan-filter","route6","reconcile.lua"):
        dests[name]="usr/lib/nradio-pdu/"+name
    dests["catalog"]="usr/lib/nradio-pdu/catalog"
    dests["nradio-pdu-dns"]="usr/lib/nradio-pdu/nradio-pdu-dns"
    dests["icon.png"]="www/luci-static/nradio/images/icon/nradio-dual-pdu.png"
    dests["advanced.htm"]="usr/lib/lua/luci/view/nrdual-advanced.htm"
    for name,path in dests.items():
        dest=root/path;dest.parent.mkdir(parents=True,exist_ok=True);shutil.copyfile(P/"files"/name,dest)
        if name == "advanced.htm":
            dest.write_text(dest.read_text().replace("@DISPLAY_VERSION@", display_version))
        if name == "view.htm":
            template = dest.read_text().replace("@DISPLAY_VERSION@", display_version)
            included = re.findall(r'<script\s+src="/luci-static/nradio-dual-pdu/([^"?]+)', template)
            if included != list(scripts):
                raise ValueError(f"Unexpected LuCI script load order: {included}")
            dest.write_text(template)
        if name == "catalog":
            dest.write_text(dest.read_text().replace("@APK_VERSION@", apk_version if apk_build else "1.5.0-1"))
        dest.chmod(0o755 if name in {"control","firewall","init","hotplug","catalog","nradio-pdu-dns","lan-filter"} else 0o644)
    i18n=root/"usr/lib/lua/luci/i18n"
    i18n.mkdir(parents=True,exist_ok=True)
    for lang in ("en","zh-cn"):
        subprocess.run([S/"staging_dir/hostpkg/bin/po2lmo",P/"i18n"/(lang+".po"),i18n/("nrdual."+lang+".lmo")],check=True)
    link=root/"etc/rc.d/S98nradio-pdu";link.parent.mkdir(parents=True);link.symlink_to("../init.d/nradio-pdu")
    (lib/"groups").mkdir();groups(lib/"groups")
    for f in (P/"pkg").iterdir():
        shutil.copyfile(f,ctl/f.name);(ctl/f.name).chmod(0o644 if f.name=="control" else 0o755)
    preinst = ctl/"preinst"
    preinst.write_text(preinst.read_text()
                       .replace("@REVISION@", "3.0.1.n0.c0" if apk_build else "2.3.9.n0.c1")
                       .replace("@TARGET@", "mediatek/filogic" if apk_build else "mediatek/mt7987"))
    args.output.parent.mkdir(parents=True,exist_ok=True)
    if apk_build:
        params = [
            S/"staging_dir/host/bin/apk", "mkpkg", "--files", root,
            "--sign-key", args.sign_key.resolve(),
            "--info", "name:luci-app-nradio-dual-pdu",
            "--info", "version:" + apk_version,
            "--info", "arch:aarch64_cortex-a53",
            "--info", "description:双 PDU 分流 · C2000MAX 官方 3.0.1 / MT5700",
            "--info", "maintainer:inst.",
            "--info", "depends:libc libgcc1 libpcap1 libmnl0 libnetfilter-conntrack3 libjson-c5 "
                      "luci-base luci-lib-ip luci-lib-jsonc luci-lib-nixio libuci-lua lua "
                      "appcenter kpcpe_icon-C2000-MAX cpetools firewall dnsmasq-full "
                      "iptables-zz-legacy ip6tables-zz-legacy ip6tables-mod-nat "
                      "ipset ip-full conntrack curl ca-bundle flock ubus uci jsonfilter odhcpd",
        ]
        for hook, script in [("pre-install", "preinst"), ("post-install", "postinst"),
                             ("post-upgrade", "postinst"), ("pre-deinstall", "prerm"),
                             ("post-deinstall", "postrm")]:
            params.extend(["--script", f"{hook}:{ctl/script}"])
        artifact = t/"plugin.apk"
        subprocess.run([*params, "--output", artifact], check=True)
        shutil.copyfile(artifact, args.output)
        print(args.output.name, args.output.stat().st_size, hashlib.sha256(args.output.read_bytes()).hexdigest())
        raise SystemExit(0)
    with (ctl/"control").open("a") as f:f.write("Installed-Size: %d\n"%sum(x.stat().st_size for x in root.rglob("*") if x.is_file() and not x.is_symlink()))
    (outer/"debian-binary").write_text("2.0\n")
    (outer/"data.tar.gz").write_bytes(pack(root));(outer/"control.tar.gz").write_bytes(pack(ctl))
    args.output.parent.mkdir(parents=True,exist_ok=True);args.output.write_bytes(pack(outer))
    print(args.output.name,args.output.stat().st_size,hashlib.sha256(args.output.read_bytes()).hexdigest())
