#!/bin/bash
set -euo pipefail
if [ "$#" != 5 ]; then echo 'Usage: prepare.sh V39_BUILD VENDOR_IMAGE VENDOR_BTF STOCK_MODULES NEW_DIRECTORY' >&2; exit 2; fi
src=$(cd "$(dirname "$0")" && pwd)
sdk=$(realpath "$1"); image=$(realpath "$2"); btf=$(realpath "$3"); stock=$(realpath "$4"); linux=$(realpath -m "$5")
echo "feb5138895e023626f47b6cc374f1f0295a44a05a591afeb48618108c11a5de2  $image" | sha256sum -c -
echo "4b4c4f30c078d4ddb7a0416e065f39c29e5ba8685390df762b5679f38ad8f0db  $btf" | sha256sum -c -
mkdir "$linux"
rsync -a --exclude=.git --exclude='*.o' --exclude='*.a' --exclude='*.ko' \
	"$sdk/build_dir/target-aarch64_cortex-a53_musl/linux-mediatek_filogic/linux-6.12.94/" "$linux/"
export ARCH=arm64 CROSS_COMPILE=aarch64-openwrt-linux-musl-
export STAGING_DIR="$sdk/staging_dir/target-aarch64_cortex-a53_musl"
export PATH="$(echo "$sdk"/staging_dir/toolchain-aarch64*/bin):$sdk/staging_dir/host/bin:$PATH"
make -s -C "$linux" mrproper
cp "$src/stock.config" "$linux/.config"
make -s -C "$linux" olddefconfig
make -s -j"$(nproc)" -C "$linux" modules_prepare
python3 "$src/export-symbols.py" "$image" "$btf" "$src/export-offsets" "$stock" "$linux/Module.symvers"
