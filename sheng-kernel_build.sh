BOOT_MODE="${3:-dual}"
DUAL_PARTLABEL="${4:-linux}"
PAGE_SIZE="${5:-4k}"
if [ "$BOOT_MODE" = "single" ]; then
    ROOT_PARTLABEL="userdata"
else
    ROOT_PARTLABEL="$DUAL_PARTLABEL"
fi
echo "⚙️ Boot mode: $BOOT_MODE (root=PARTLABEL=$ROOT_PARTLABEL, page_size=$PAGE_SIZE)"

# 仅在未设置环境变量时配置ccache
if [ -z "$CCACHE_DIR" ]; then
    export CCACHE_DIR="/home/runner/.ccache"
    export CCACHE_MAXSIZE="10G"
    export CCACHE_SLOPPINESS="file_macro,locale,time_macros"
fi

# 确保ccache目录存在
mkdir -p "$CCACHE_DIR"

# 确保ccache优先使用clang
export CC="ccache clang"
export CXX="ccache clang++"
export AR="llvm-ar"
export NM="llvm-nm"
export OBJCOPY="llvm-objcopy"
export OBJDUMP="llvm-objdump"
export READELF="llvm-readelf"
export STRIP="llvm-strip"

git clone https://github.com/alghiffaryfa19/sm8550-mainline.git --branch sheng-7.3.4 --depth 1 linux
cd linux

# MIPPS
# wget https://github.com/code002-2/sm8550-mainline/commit/57512186fc43a902e38945da91c656dc36400362.patch
# git apply *patch
# rm *patch

for p in ../patch/*.patch; do
    [ -f "$p" ] || continue
    if git apply --check "$p"; then
        git apply "$p"
        echo "✅ Patch $(basename "$p") berhasil diterapkan!"
    else
        echo "❌ Gagal menerapkan patch $(basename "$p")!"
        exit 1
    fi
done

cp ../sm8550.config .config
if [ "$PAGE_SIZE" = "16k" ]; then
    echo "⚙️ Enabling CONFIG_ARM64_16K_PAGES=y (native Apple Silicon 16KB page size)..."
    ./scripts/config --disable ARM64_4K_PAGES --disable ARM64_64K_PAGES --enable ARM64_16K_PAGES
    ./scripts/config --set-str LOCALVERSION "-16k"
fi
make ARCH=arm64 CC="ccache clang" LLVM=1 olddefconfig
grep -E "CONFIG_ARM64_.*_PAGES|CONFIG_LOCALVERSION=" .config || true

make -j$(nproc) ARCH=arm64 CC="ccache clang" LLVM=1
_kernel_version="$(make kernelrelease -s)"


sed -i "s/Version:.*/Version: ${_kernel_version}/" ../linux-xiaomi-sheng/DEBIAN/control

PKGDIR=../linux-xiaomi-sheng
ARCH=arm64

# =========================
# Systemd fast shutdown config (wait n see)
# =========================
#mkdir -p $PKGDIR/etc/systemd/system.conf.d
#cat <<EOF > $PKGDIR/etc/systemd/system.conf.d/99-fast-shutdown.conf
#[Manager]
#DefaultTimeoutStopSec=10s
#DefaultTimeoutAbortSec=10s
#EOF

# =========================
# Install kernel images
# =========================
mkdir -p $PKGDIR/boot

install -Dm644 arch/$ARCH/boot/Image.gz \
    $PKGDIR/boot/Image.gz

install -Dm644 arch/$ARCH/boot/Image \
    $PKGDIR/boot/Image

install -Dm644 arch/$ARCH/boot/dts/qcom/sm8550-xiaomi-sheng.dtb \
    $PKGDIR/boot/sm8550-xiaomi-sheng.dtb

install -Dm644 .config \
    $PKGDIR/boot/config-${_kernel_version}

install -Dm644 System.map \
    $PKGDIR/boot/System.map-${_kernel_version}
    
chmod +x ../mkbootimg

cat arch/arm64/boot/Image.gz arch/arm64/boot/dts/qcom/sm8550-xiaomi-sheng.dtb > Image.gz-dtb_sheng

install -Dm644 Image.gz-dtb_sheng \
    $PKGDIR/boot/Image.gz-dtb_sheng

mv Image.gz-dtb_sheng zImage_sheng
if [ "$BOOT_MODE" = "single" ]; then
    ../mkbootimg --kernel zImage_sheng --cmdline "root=PARTLABEL=userdata rootwait rw fsck.repair=yes console=tty0 quiet loglevel=3 audit=0 udmabuf.size_limit_mb=512 swiotlb=8192" --base 0x00000000 --kernel_offset 0x00008000 --tags_offset 0x01e00000 --pagesize 4096 --id -o ../boot_sheng_singleboot.img
else
    ../mkbootimg --kernel zImage_sheng --cmdline "root=PARTLABEL=${ROOT_PARTLABEL} rootwait rw fsck.repair=yes console=tty0 quiet loglevel=3 audit=0 udmabuf.size_limit_mb=512 swiotlb=8192" --base 0x00000000 --kernel_offset 0x00008000 --tags_offset 0x01e00000 --pagesize 4096 --id -o ../boot_sheng_dualboot.img
    ../mkbootimg --kernel zImage_sheng --cmdline "root=PARTLABEL=${ROOT_PARTLABEL} rootwait rw fsck.repair=yes console=tty0 quiet loglevel=3 audit=0 msm.gem_hugepages=1 udmabuf.size_limit_mb=512 swiotlb=8192" --base 0x00000000 --kernel_offset 0x00008000 --tags_offset 0x01e00000 --pagesize 4096 --id -o ../boot_sheng_dualboot_xnulinux.img
fi

ukify build \
  --linux=arch/arm64/boot/Image \
  --devicetree=arch/arm64/boot/dts/qcom/sm8550-xiaomi-sheng.dtb \
  --cmdline="root=PARTLABEL=${ROOT_PARTLABEL} rootwait rw console=tty0 quiet loglevel=3 audit=0 udmabuf.size_limit_mb=512 swiotlb=8192" \
  --output=../bootaa64.efi

# =========================
# Build ESP IMG (FAT32) containing EFI/BOOT/bootaa64.efi
# =========================
ESP_IMG=../esp_sheng.img
EFI_FILE=../bootaa64.efi

# Calculate image size: EFI file size + 1MB overhead, rounded up to nearest MB
EFI_SIZE_KB=$(( ($(stat -c%s "$EFI_FILE") / 1024) + 1 ))
IMG_SIZE_KB=$(( EFI_SIZE_KB + 1024 ))

# Create empty image and format as FAT32
dd if=/dev/zero of="$ESP_IMG" bs=1K count="$IMG_SIZE_KB"
mformat -i "$ESP_IMG" -F ::

# Create EFI/BOOT directory structure and copy bootaa64.efi
mmd -i "$ESP_IMG" ::EFI
mmd -i "$ESP_IMG" ::EFI/BOOT
mcopy -i "$ESP_IMG" "$EFI_FILE" ::EFI/BOOT/bootaa64.efi

echo "ESP image created: $ESP_IMG"

#rm $1/linux-xiaomi-sheng/usr/dummy

make -j$(nproc) ARCH=arm64 CC="ccache clang" LLVM=1 INSTALL_MOD_PATH=../linux-xiaomi-sheng modules_install
rm -f ../linux-xiaomi-sheng/lib/modules/${_kernel_version}/build ../linux-xiaomi-sheng/lib/modules/${_kernel_version}/source

# Install kernel headers untuk build modul (DKMS/extmod) dan buat symlink /lib/modules/<ver>/build
srctree=. objtree=. SRCARCH=arm64 KCONFIG_CONFIG=.config HOSTCC="clang" CC="clang" ./scripts/package/install-extmod-build ../linux-xiaomi-sheng/usr/src/linux-headers-${_kernel_version}
ln -sf /usr/src/linux-headers-${_kernel_version} ../linux-xiaomi-sheng/lib/modules/${_kernel_version}/build

cd ..
git clone https://github.com/alghiffaryfa19/sheng-firmware
cd sheng-firmware

cd ..
mkdir -p firmware-xiaomi-sheng/usr/lib/firmware
cp -r sheng-firmware/* firmware-xiaomi-sheng/usr/lib/firmware/

git clone https://github.com/map220v/alsa-ucm-conf
mkdir -p alsa-xiaomi-sheng/usr/share/alsa
cp -r alsa-ucm-conf/ucm2 alsa-xiaomi-sheng/usr/share/alsa/

dpkg-deb --build --root-owner-group linux-xiaomi-sheng
dpkg-deb --build --root-owner-group firmware-xiaomi-sheng
dpkg-deb --build --root-owner-group alsa-xiaomi-sheng
dpkg-deb --build --root-owner-group sheng-devauth
