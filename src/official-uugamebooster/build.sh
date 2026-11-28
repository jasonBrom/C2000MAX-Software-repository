#!/bin/bash
# SPDX-License-Identifier: Apache-2.0
set -euo pipefail
if [ "$#" != 4 ]; then
	echo "Usage: build.sh V39_BUILD STOCK_PREPARED_KERNEL OUTPUT_DIRECTORY SIGN_KEY" >&2
	exit 2
fi
src=$(cd "$(dirname "$0")" && pwd)
repo=$(cd "$src/../.." && pwd)
sdk=$(realpath "$1"); linux=$(realpath "$2"); out=$(realpath -m "$3"); key=$(realpath "$4")
apk="$sdk/staging_dir/host/bin/apk"
tools=("$sdk"/staging_dir/toolchain-aarch64*/bin)
export ARCH=arm64 CROSS_COMPILE=aarch64-openwrt-linux-musl-
export PATH="${tools[0]}:$sdk/staging_dir/host/bin:$PATH"
export STAGING_DIR="$sdk/staging_dir/target-aarch64_cortex-a53_musl"
echo "f4058a98ad49b4e52c304bc3f6ea02b915832c47a6643fd6ce771be977ebafb3  $linux/Module.symvers" | sha256sum -c -
echo "c9df3ef20f9f0393ba5f63e413a0c11d961413636b4ca3956e61a623ca4570cf  $linux/.config" | sha256sum -c -
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
version=1.1.1-r1
ext="$work/modules"; root="$work/root"; lib="$root/usr/libexec/uu-stock"; luci="$root/usr/lib/lua/luci"
mkdir -p "$ext" "$lib" "$out" "$work/ip"
cp "$src/kmods/Makefile" "$linux/net/ipv4/netfilter/nf_socket_ipv4.c" \
	"$linux/net/ipv6/netfilter/nf_socket_ipv6.c" "$linux/net/netfilter/xt_socket.c" "$ext/"
make -s -C "$linux" -j4 M="$ext" modules
for ko in "$ext"/*.ko; do "${CROSS_COMPILE}strip" --strip-debug -o "$lib/${ko##*/}" "$ko"; done
ipt=("$sdk"/build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic/iptables-1.8.10/ipkg-aarch64_cortex-a53/iptables-mod-socket/usr/lib/iptables/libxt_socket.so)
install -m644 "${ipt[0]}" "$lib/libxt_socket.so"
upstream="$repo/build-inputs/nradio-3.0.1-store-deps"
"$apk" --no-network --repositories-file /dev/null --arch aarch64_cortex-a53 --keys-dir "$upstream" \
	-X "$upstream/packages.adb" fetch -o "$work" ip-full
ipapk="$work/ip-full-6.18.0-r2.apk"
echo "d9dd68c39d294d59050f8bafad581e4acc40eb38412c1fac6e067b7c2b4dba86  $ipapk" | sha256sum -c -
"$apk" --allow-untrusted extract --destination "$work/ip" "$ipapk"
install -m755 "$work/ip/usr/libexec/ip-full" "$lib/ip"
install -Dm644 "$src/files/config" "$root/etc/config/uuplugin"
install -Dm755 "$src/files/init" "$root/etc/init.d/uuplugin"
install -Dm755 "$src/files/launcher" "$root/usr/libexec/uuplugin-launcher"
install -Dm755 "$src/files/service" "$root/usr/libexec/uuplugin-service"
install -m755 "$src/files/xt-rule" "$src/pkg/refresh" "$lib/"
install -m644 "$src/files/xt.lua" "$lib/"
install -Dm644 "$src/files/controller.lua" "$luci/controller/nradio_adv/uuplugin.lua"
install -Dm755 "$src/files/uuclearnat" "$root/usr/bin/uuclearnat"
install -Dm644 "$src/files/advanced.htm" "$luci/view/uuplugin/advanced.htm"
install -Dm644 "$src/files/settings.html" "$luci/view/uuplugin/settings.htm"
sed -i "s/@VERSION@/$version/g" "$luci/view/uuplugin/settings.htm"
install -Dm644 -t "$root/www/luci-static/uuplugin" "$src/files/settings.css" "$src/files/settings.js"
install -Dm644 -t "$root/www/luci-static/uuplugin" "$src/files/"*.png
install -Dm644 -t "$root/usr/share/licenses/luci-app-uugamebooster" "$src/licenses/"* "$src/NOTICE"
pkg=luci-app-uugamebooster
fakeroot "$apk" mkpkg -I "name:$pkg" -I "version:$version" -I arch:aarch64_cortex-a53 \
	-I 'description:NetEase UU game acceleration for stock C2000MAX 3.0.1' \
	-I 'maintainer:inst.' -I 'license:Apache-2.0 AND GPL-2.0-only' \
	-I 'depends:kernel=6.12.94~af9a5436619ffd542068ed848a54b127-r1 luci-base luci-lib-nixio luci-lib-jsonc ca-bundle curl jsonfilter flock firewall iptables-zz-legacy ip6tables-zz-legacy iptables-mod-tproxy kmod-ipt-tproxy kmod-ipt-nat kmod-ipt-nat-extra kmod-nf-conntrack-netlink kmod-tun libbpf1 libelf1 libmnl0 libxtables12' \
	--files "$root" --script "pre-install:$src/pkg/check" --script "pre-upgrade:$src/pkg/pre-upgrade" \
	--script "post-install:$src/pkg/install" --script "post-upgrade:$src/pkg/install" \
	--script "pre-deinstall:$src/pkg/stop" --script "post-deinstall:$src/pkg/remove" \
	--sign-key "$key" --output "$out/$pkg-$version.apk"
"$apk" --keys-dir "$repo/keys" verify "$out/$pkg-$version.apk"
