set -e

IMAGE_SIZE="8G"
FILESYSTEM_UUID="ee8d3593-59b1-480e-a3b6-4fefb17ee7d8"

if [ $# -lt 2 ]; then
    echo "Usage: $0 <distro-variant> <kernel>"
    exit 1
fi

if [ "$(id -u)" -ne 0 ]; then
    echo "Run as root"
    exit 1
fi

DISTRO=$1
KERNEL=$2
USERNAME=$3
PASSWORD=$4
BOOT_MODE="${5:-dual}"
DUAL_PARTLABEL="${6:-linux}"

distro_type=$(echo "$DISTRO" | cut -d'-' -f1)
distro_variant=$(echo "$DISTRO" | cut -d'-' -f2)

if [ "$distro_type" != "debian" ]; then
    echo "Only debian supported"
    exit 1
fi

distro_version="trixie"

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")

# 🔥 MULTI FLAVOUR
if [ "$distro_variant" = "cli" ]; then
    FLAVOURS=("cli")
elif [ "$distro_variant" = "macos" ]; then
    FLAVOURS=("macos-cage")
else
    FLAVOURS=("gnome-shell-mobile")
fi
BOOTMODES=("$BOOT_MODE")

for FLAVOUR in "${FLAVOURS[@]}"; do
for MODE in "${BOOTMODES[@]}"; do

echo ""
echo "======================================"
echo "🚀 BUILD: $FLAVOUR - $MODE"
echo "======================================"

ROOTFS_IMG="${distro_type}_${distro_version}_${FLAVOUR}_${MODE}_${TIMESTAMP}.img"

rm -rf rootdir || true

truncate -s $IMAGE_SIZE "$ROOTFS_IMG"
mkfs.ext4 -U "$FILESYSTEM_UUID" -O ^metadata_csum_seed "$ROOTFS_IMG"

mkdir rootdir
mount -o loop "$ROOTFS_IMG" rootdir

# bootstrap
debootstrap --arch=arm64 "$distro_version" rootdir http://deb.debian.org/debian/

# mount
mount --bind /dev rootdir/dev
mount --bind /dev/pts rootdir/dev/pts
mount -t proc proc rootdir/proc
mount -t sysfs sys rootdir/sys

# base packages
chroot rootdir apt update
chroot rootdir apt install -y \
    systemd sudo vim wget curl \
    network-manager openssh-server \
    wpasupplicant dbus initramfs-tools zstd

echo "📦 Installing device-specific .deb packages..."

# Copy semua .deb ke rootfs
wget https://github.com/ianchb/xiaomi-mipps-auth/releases/download/0.21/xiaomi-mipps-auth_0.21_arm64.deb
wget https://github.com/ianchb/xiaomi-sheng-thp/releases/download/v0.3.9/xiaomi-sheng-thp_0.3.9_arm64.deb
wget https://github.com/ianchb/xiaomi-sheng-fingerprint/releases/download/v0.1.4/xiaomi-sheng-fingerprint_0.1.4_arm64.deb
wget https://github.com/ianchb/xiaomi-sheng-keyboard-helper/releases/download/v0.2.0/xiaomi-sheng-keyboard-helper_0.2.0_arm64.deb
cp *.deb rootdir/tmp/

# Install dependency dulu (biar aman)
chroot rootdir apt install -y \
    libglib2.0-0 \
    libprotobuf-c1 \
    libqmi-glib5 \
    libmbim-glib4 || true

# Install satu per satu (biar gampang debug kalau gagal)
# debug
ls -lah rootdir/tmp/

chroot rootdir bash -c 'apt update && apt install -y --allow-downgrades -o Dpkg::Options::="--force-overwrite" /tmp/*.deb' || exit 1

echo "✅ All custom .deb installed"

# root password
chroot rootdir bash -c "echo -e '1234\n1234' | passwd root"

echo "xiaomi-$FLAVOUR-$MODE" > rootdir/etc/hostname

# =========================
# 🖥️ DESKTOP
# =========================
if [ "$distro_variant" = "desktop" ]; then

    if [ "$FLAVOUR" = "plasma-mobile" ]; then
        chroot rootdir apt install -y \
            plasma-mobile konsole sddm firefox-esr

        chroot rootdir systemctl disable gdm3 2>/dev/null || true
        chroot rootdir systemctl enable sddm

    elif [ "$FLAVOUR" = "gnome-shell-mobile" ]; then
    
        cat > rootdir/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb deb-src
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb deb-src
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF

    : > rootdir/etc/apt/sources.list

        chroot rootdir apt update

        chroot rootdir apt-get build-dep -y gnome-shell mutter gnome-settings-daemon
        chroot rootdir apt install -y \
            gnome-shell gnome-session gnome-terminal gdm3 firefox-esr gnome-console

        wget https://github.com/alghiffaryfa19/gnome-shell-mobile-builder/releases/download/gnome-shell-48/gnome-shell-mobile.deb
        wget https://github.com/alghiffaryfa19/gnome-shell-mobile-builder/releases/download/mutter-48/mutter-mobile.deb
        wget https://github.com/alghiffaryfa19/gnome-shell-mobile-builder/releases/download/gsd-48/gsd-mobile.deb

        

        cp ./*.deb rootdir/tmp/
        chroot rootdir bash -c 'apt-get install -y --allow-downgrades -o Dpkg::Options::="--force-overwrite" /tmp/*.deb'
        
        chroot rootdir apt-mark hold gnome-shell mutter gnome-settings-daemon

        chroot rootdir systemctl enable gdm3

        git clone https://github.com/phildevprog/force-phone-mode.git rootdir/.local/share/gnome-shell/extensions/force-phone-mode@phildevprog.com
        chroot rootdir gnome-extensions enable force-phone-mode@phildevprog.com
        
    fi

    # user
    chroot rootdir useradd -m -s /bin/bash $USERNAME
    echo "$USERNAME:$PASSWORD" | chroot rootdir chpasswd
    chroot rootdir usermod -aG sudo $USERNAME

    # autologin
    if [ "$FLAVOUR" = "lomiri" ]; then
        mkdir -p rootdir/etc/lightdm/lightdm.conf.d
        cat > rootdir/etc/lightdm/lightdm.conf.d/50-autologin.conf <<EOF
[Seat:*]
autologin-user=$USERNAME
autologin-user-timeout=0
user-session=lomiri
greeter-session=lightdm-gtk-greeter
EOF

    else
        mkdir -p rootdir/etc/gdm3
        cat > rootdir/etc/gdm3/daemon.conf <<EOF
[daemon]
AutomaticLoginEnable=true
AutomaticLogin=$USERNAME
EOF
    fi

    chroot rootdir systemctl enable NetworkManager
    chroot rootdir systemctl set-default graphical.target

# =========================
# 💻 MINIMAL CLI-ONLY (NO GNOME, NO AUTO-CAGE — MANUAL INSTALL VIA NMCLI/APT)
# =========================
elif [ "$distro_variant" = "cli" ]; then
    echo "💻 Configuring minimal Debian Trixie CLI-only rootfs (keyboard + login + nmcli + USB SSH)..."

    cat > rootdir/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
    : > rootdir/etc/apt/sources.list

    chroot rootdir apt update
    chroot rootdir apt install -y --no-install-recommends \
        ca-certificates iproute2 brightnessctl zram-tools \
        kbd console-setup python3

    # Create user with full hardware group access
    chroot rootdir useradd -m -s /bin/bash "$USERNAME"
    echo "$USERNAME:$PASSWORD" | chroot rootdir chpasswd
    chroot rootdir usermod -aG sudo,video,render,audio,input,netdev "$USERNAME" || true

    # Allow login/autologin to succeed when kernel cmdline has audit=0
    sed -i 's/^\(session[[:space:]]*\)required\([[:space:]]*pam_loginuid\.so\)/\1optional\2/' rootdir/etc/pam.d/login 2>/dev/null || true

    # Autologin directly to clean bash CLI on tty1 (no Cage/Wayland autostart)
    mkdir -p rootdir/etc/systemd/system/getty@tty1.service.d
    cat > rootdir/etc/systemd/system/getty@tty1.service.d/autologin.conf <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $USERNAME --noclear %I \$TERM
EOF

    # USB Ethernet gadget (ECM) for SSH debug over USB-C (172.16.42.1/24)
    cat > rootdir/usr/local/bin/usb-gadget-net.sh <<'EOF'
#!/usr/bin/env bash
set -e
modprobe libcomposite 2>/dev/null || true
G=/sys/kernel/config/usb_gadget/g1
[ -d /sys/kernel/config/usb_gadget ] || mount -t configfs none /sys/kernel/config 2>/dev/null || exit 0
[ -d "$G" ] && exit 0
mkdir -p "$G"
echo 0x1d6b > "$G/idVendor"
echo 0x0104 > "$G/idProduct"
mkdir -p "$G/strings/0x409"
echo "sheng-linux" > "$G/strings/0x409/serialnumber"
echo "Xiaomi" > "$G/strings/0x409/manufacturer"
echo "Pad 6S Pro Linux" > "$G/strings/0x409/product"
mkdir -p "$G/configs/c.1/strings/0x409"
echo "ECM" > "$G/configs/c.1/strings/0x409/configuration"
mkdir -p "$G/functions/ecm.usb0"
ln -sf "$G/functions/ecm.usb0" "$G/configs/c.1/"
UDC=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1)
  [ -n "$UDC" ] && break
  sleep 1
done
[ -n "$UDC" ] && echo "$UDC" > "$G/UDC"
sleep 1
ip link set usb0 up 2>/dev/null || true
ip addr add 172.16.42.1/24 dev usb0 2>/dev/null || true
EOF
    chmod 0755 rootdir/usr/local/bin/usb-gadget-net.sh
    cat > rootdir/etc/systemd/system/usb-gadget-net.service <<'EOF'
[Unit]
Description=USB ECM Ethernet Gadget (172.16.42.1)
After=systemd-udev-settle.service local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/usb-gadget-net.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    chroot rootdir systemctl enable NetworkManager ssh usb-gadget-net.service
    chroot rootdir systemctl enable sheng-devauth 2>/dev/null || true
    chroot rootdir systemctl set-default multi-user.target

# =========================
# 🍎 MINIMAL MACOS USERSPACE (NO GNOME — CAGE WAYLAND + BOOT MENU)
# =========================
elif [ "$distro_variant" = "macos" ]; then
    echo "🍎 Configuring minimal Debian Trixie + Cage Wayland + Direct macOS Userspace (no GNOME)..."

    cat > rootdir/etc/apt/sources.list.d/debian.sources <<EOF
Types: deb
URIs: http://deb.debian.org/debian
Suites: trixie trixie-updates
Components: main contrib non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg

Types: deb
URIs: http://security.debian.org/debian-security
Suites: trixie-security
Components: main contrib non-free-firmware
Signed-By: /usr/share/keyrings/debian-archive-keyring.gpg
EOF
    : > rootdir/etc/apt/sources.list

    chroot rootdir apt update
    chroot rootdir apt install -y --no-install-recommends \
        cage foot fonts-dejavu-core seatd xwayland \
        mesa-vulkan-drivers libegl1 libgbm1 libdrm2 libwayland-client0 libwayland-egl1 libxkbcommon0 \
        pipewire pipewire-pulse pipewire-alsa wireplumber alsa-utils \
        python3 ca-certificates iproute2 brightnessctl zram-tools \
        kbd console-setup

    # Create user with full hardware group access (DRM, input, audio, seat, network)
    chroot rootdir useradd -m -s /bin/bash "$USERNAME"
    echo "$USERNAME:$PASSWORD" | chroot rootdir chpasswd
    chroot rootdir usermod -aG sudo,video,render,audio,input,netdev "$USERNAME" || true
    chroot rootdir usermod -aG _seatd "$USERNAME" 2>/dev/null || chroot rootdir usermod -aG seat "$USERNAME" 2>/dev/null || true

    # Allow passwordless sudo for reboot/poweroff from boot menu
    echo "$USERNAME ALL=(ALL) NOPASSWD: /sbin/reboot, /sbin/poweroff" > "rootdir/etc/sudoers.d/90-$USERNAME-power"
    chmod 0440 "rootdir/etc/sudoers.d/90-$USERNAME-power"

    # Realtime priority headroom for ikernel UI + PipeWire audio threads (SCHED_FIFO 1..45)
    mkdir -p rootdir/etc/security/limits.d
    cat > rootdir/etc/security/limits.d/99-macos-rt.conf <<'EOF'
@video - rtprio 45
@audio - rtprio 45
@video - memlock unlimited
EOF

    # Install prebuilt xnu-macos-runtime_arm64.deb (ikernel 0x4147 + fwprep + xnu-wayland-display + NativeAdrenoMetal-mac.bundle + boot menu)
    RUNTIME_DEB_URL="${XNU_RUNTIME_DEB_URL:-https://github.com/alghiffaryfa19/xnu-userspaces/releases/download/runtime-latest/xnu-macos-runtime_arm64.deb}"
    echo "📦 Downloading prebuilt xnu-macos-runtime_arm64.deb from $RUNTIME_DEB_URL ..."
    if wget -q -O rootdir/tmp/xnu-macos-runtime_arm64.deb "$RUNTIME_DEB_URL"; then
        chroot rootdir bash -c 'apt install -y --allow-downgrades -o Dpkg::Options::="--force-overwrite" /tmp/xnu-macos-runtime_arm64.deb'
        rm -f rootdir/tmp/xnu-macos-runtime_arm64.deb
        echo "✅ Installed xnu-macos-runtime_arm64.deb (zero compilers needed in rootfs!)"
    else
        echo "⚠️ WARNING: Could not download $RUNTIME_DEB_URL yet. Publish 'Build xnu-macos-runtime_arm64.deb' in xnu-userspaces first!"
        exit 1
    fi

    # Allow login/autologin to succeed when kernel cmdline has audit=0 (prevents pam_loginuid PAM_ABORT)
    sed -i 's/^\(session[[:space:]]*\)required\([[:space:]]*pam_loginuid\.so\)/\1optional\2/' rootdir/etc/pam.d/login 2>/dev/null || true

    # Autologin on tty1 (no display manager / GDM3)
    mkdir -p rootdir/etc/systemd/system/getty@tty1.service.d
    cat > rootdir/etc/systemd/system/getty@tty1.service.d/autologin.conf <<EOF
[Service]
ExecStart=
ExecStart=-/sbin/agetty --autologin $USERNAME --noclear %I \$TERM
EOF

    # Trigger boot menu automatically on tty1 login
    cat >> "rootdir/home/$USERNAME/.bash_profile" <<'EOF'

# Auto-launch macOS / CLI boot menu on tty1
if [ -z "${DISPLAY:-}" ] && [ -z "${WAYLAND_DISPLAY:-}" ] && [ "$(tty 2>/dev/null)" = "/dev/tty1" ] && [ -z "${MACOS_BOOT_MENU_SHOWN:-}" ]; then
  export MACOS_BOOT_MENU_SHOWN=1
  exec /usr/local/bin/macos-boot-menu
fi
EOF
    chroot rootdir chown "$USERNAME:$USERNAME" "/home/$USERNAME/.bash_profile"

    # USB Ethernet gadget (ECM) for emergency SSH debug over USB-C (172.16.42.1/24)
    cat > rootdir/usr/local/bin/usb-gadget-net.sh <<'EOF'
#!/usr/bin/env bash
set -e
modprobe libcomposite 2>/dev/null || true
G=/sys/kernel/config/usb_gadget/g1
[ -d /sys/kernel/config/usb_gadget ] || mount -t configfs none /sys/kernel/config 2>/dev/null || exit 0
[ -d "$G" ] && exit 0
mkdir -p "$G"
echo 0x1d6b > "$G/idVendor"
echo 0x0104 > "$G/idProduct"
mkdir -p "$G/strings/0x409"
echo "sheng-linux" > "$G/strings/0x409/serialnumber"
echo "Xiaomi" > "$G/strings/0x409/manufacturer"
echo "Pad 6S Pro Linux" > "$G/strings/0x409/product"
mkdir -p "$G/configs/c.1/strings/0x409"
echo "ECM" > "$G/configs/c.1/strings/0x409/configuration"
mkdir -p "$G/functions/ecm.usb0"
ln -sf "$G/functions/ecm.usb0" "$G/configs/c.1/"
UDC=""
for _ in 1 2 3 4 5 6 7 8 9 10; do
  UDC=$(ls /sys/class/udc 2>/dev/null | head -n 1)
  [ -n "$UDC" ] && break
  sleep 1
done
[ -n "$UDC" ] && echo "$UDC" > "$G/UDC"
sleep 1
ip link set usb0 up 2>/dev/null || true
ip addr add 172.16.42.1/24 dev usb0 2>/dev/null || true
EOF
    chmod 0755 rootdir/usr/local/bin/usb-gadget-net.sh
    cat > rootdir/etc/systemd/system/usb-gadget-net.service <<'EOF'
[Unit]
Description=USB ECM Ethernet Gadget (172.16.42.1)
After=systemd-udev-settle.service local-fs.target

[Service]
Type=oneshot
ExecStart=/usr/local/bin/usb-gadget-net.sh
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

    chroot rootdir systemctl enable NetworkManager seatd ssh usb-gadget-net.service
    chroot rootdir systemctl enable sheng-devauth 2>/dev/null || true
    chroot rootdir systemctl set-default multi-user.target
fi

# =========================
# 💽 FSTAB (INI KUNCI)
# =========================

if [ "$MODE" = "dual" ]; then
    echo "PARTLABEL=${DUAL_PARTLABEL} / ext4 defaults,x-systemd.growfs 0 1" > rootdir/etc/fstab
else
    echo "PARTLABEL=userdata / ext4 defaults,x-systemd.growfs 0 1" > rootdir/etc/fstab
fi

# Device-specific configs ported from mumuxiao722/sheng-fedora-packages (ALSA UCM2, Wi-Fi MAC,
# Bluetooth MAC fix, quiet console, backlight sudoers, suspend tuning, udev internal storage rules)
echo "📦 Installing Xiaomi Pad 6S Pro (sheng) device-specific configs..."
rm -rf /tmp/sheng-fedora-packages
if git clone --depth 1 https://github.com/mumuxiao722/sheng-fedora-packages.git /tmp/sheng-fedora-packages; then
    # 1. ALSA UCM2 + modprobe config
    mkdir -p rootdir/etc/modprobe.d rootdir/usr/share/alsa/ucm2/Xiaomi/sheng rootdir/usr/share/alsa/ucm2/conf.d/sm8550
    cp -a /tmp/sheng-fedora-packages/alsa-xiaomi-sheng/etc/modprobe.d/* rootdir/etc/modprobe.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/alsa-xiaomi-sheng/usr/share/alsa/ucm2/Xiaomi/sheng/* rootdir/usr/share/alsa/ucm2/Xiaomi/sheng/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/alsa-xiaomi-sheng/usr/share/alsa/ucm2/conf.d/sm8550/* rootdir/usr/share/alsa/ucm2/conf.d/sm8550/ 2>/dev/null || true

    # 2. Device support configs (Wi-Fi MAC, quiet console, udev, rmtfs drop-in, suspend tuning, BT MAC fix, backlight sudoers)
    mkdir -p rootdir/etc/sudoers.d rootdir/etc/NetworkManager/conf.d rootdir/etc/sysctl.d \
             rootdir/etc/udev/rules.d rootdir/etc/systemd/system/rmtfs.service.d rootdir/usr/libexec
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/etc/sudoers.d/* rootdir/etc/sudoers.d/ 2>/dev/null || true
    chmod 0440 rootdir/etc/sudoers.d/* 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/NetworkManager/conf.d/* rootdir/etc/NetworkManager/conf.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/modprobe.d/* rootdir/etc/modprobe.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/sysctl.d/* rootdir/etc/sysctl.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/udev/rules.d/* rootdir/etc/udev/rules.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/systemd/system/rmtfs.service.d/* rootdir/etc/systemd/system/rmtfs.service.d/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/libexec/* rootdir/usr/libexec/ 2>/dev/null || true
    chmod 0755 rootdir/usr/libexec/bootmac-fix rootdir/usr/libexec/sheng-suspend-tuning 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/systemd/system/bootmac-fix-bluetooth.service rootdir/etc/systemd/system/ 2>/dev/null || true
    cp -a /tmp/sheng-fedora-packages/sheng-device-support/usr/lib/systemd/system/sheng-suspend-tuning.service rootdir/etc/systemd/system/ 2>/dev/null || true
    chroot rootdir systemctl enable bootmac-fix-bluetooth.service sheng-suspend-tuning.service 2>/dev/null || true
    rm -rf /tmp/sheng-fedora-packages
fi

# Auto-bind Xiaomi Pad 6S Pro pogo-pin keyboard (nanosic_wn8030) after rootfs mount
cat > rootdir/etc/systemd/system/nanosic-keyboard-bind.service <<'EOF'
[Unit]
Description=Bind Xiaomi Pad 6S Pro pogo-pin keyboard (nanosic_wn8030) after rootfs mount
After=local-fs.target
Before=getty@tty1.service

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'if [ ! -e /sys/bus/i2c/drivers/nanosic_wn8030/2-004c ] && [ -w /sys/bus/i2c/drivers/nanosic_wn8030/bind ]; then echo 2-004c > /sys/bus/i2c/drivers/nanosic_wn8030/bind; fi'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

# First-boot 6 GiB swapfile service (prevents macOS jetsam OOM kills on 7.3 GiB RAM)
cat > rootdir/etc/systemd/system/sheng-swapfile.service <<'EOF'
[Unit]
Description=Create and enable 6 GiB swapfile on first boot
After=local-fs.target systemd-growfs@-.service
ConditionPathExists=!/swapfile

[Service]
Type=oneshot
ExecStart=/bin/sh -c 'fallocate -l 6G /swapfile && chmod 600 /swapfile && mkswap /swapfile && swapon /swapfile && (grep -q "^/swapfile " /etc/fstab || echo "/swapfile none swap sw,pri=10 0 0" >> /etc/fstab)'
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

chroot rootdir systemctl enable nanosic-keyboard-bind.service sheng-swapfile.service 2>/dev/null || true
chroot rootdir usermod -aG input,video,render,audio,bluetooth "$USERNAME" 2>/dev/null || true

# Build initramfs explicitly for the installed kernel version in /lib/modules
KVER=$(ls rootdir/lib/modules 2>/dev/null | head -n 1 || true)
if [ -n "$KVER" ]; then
    echo "🔧 Building initramfs for kernel: $KVER"
    chroot rootdir update-initramfs -c -k "$KVER"
fi
chroot rootdir apt clean

# Build Android boot.img WITH initramfs (required by Xiaomi Pad 6S Pro ABL for reliable boot)
INITRD_FILE=$(ls rootdir/boot/initrd.img-* 2>/dev/null | head -n 1 || true)
KIMG_FILE="rootdir/boot/Image.gz-dtb_sheng"
if [ -f "$KIMG_FILE" ] && [ -f "$INITRD_FILE" ]; then
    chmod +x ./mkbootimg
    if [ "$MODE" = "dual" ]; then
        BOOT_PARTLABEL="$DUAL_PARTLABEL"
    else
        BOOT_PARTLABEL="userdata"
    fi
    BOOT_IMG_OUT="boot_${FLAVOUR}_${MODE}_${TIMESTAMP}.img"
    ./mkbootimg \
        --kernel "$KIMG_FILE" \
        --ramdisk "$INITRD_FILE" \
        --cmdline "root=PARTLABEL=${BOOT_PARTLABEL} rootwait rw fsck.repair=yes console=tty0 quiet loglevel=3 audit=0 udmabuf.size_limit_mb=512 swiotlb=8192" \
        --base 0x00000000 \
        --kernel_offset 0x00008000 \
        --ramdisk_offset 0x01000000 \
        --tags_offset 0x01e00000 \
        --pagesize 4096 \
        --id \
        -o "$BOOT_IMG_OUT"
    echo "✅ DONE BOOT IMG (with initramfs): $BOOT_IMG_OUT ($(du -h "$BOOT_IMG_OUT" | cut -f1))"
else
    echo "❌ WARNING: Missing KIMG_FILE ($KIMG_FILE) or INITRD_FILE ($INITRD_FILE)"
    ls -la rootdir/boot/ rootdir/lib/modules/ || true
    exit 1
fi

# unmount
umount rootdir/dev/pts || true
umount rootdir/dev || true
umount rootdir/proc || true
umount rootdir/sys || true
umount rootdir || true

rm -rf rootdir

# Shrink ext4 image below 4 GiB (required by Xiaomi Pad 6S Pro ABL fastboot flash userdata,
# which corrupts offsets >= 4 GiB; x-systemd.growfs expands / to full userdata on first boot)
e2fsck -fy "$ROOTFS_IMG" || true
resize2fs -M "$ROOTFS_IMG"
EXT4_BLOCKS=$(dumpe2fs -h "$ROOTFS_IMG" 2>/dev/null | awk '/^Block count:/ {print $3}')
if [ -n "$EXT4_BLOCKS" ] && [ "$EXT4_BLOCKS" -gt 0 ]; then
    truncate -s $((EXT4_BLOCKS * 4096)) "$ROOTFS_IMG"
fi
e2fsck -fn "$ROOTFS_IMG" || true

echo "✅ DONE: $ROOTFS_IMG ($(du -h "$ROOTFS_IMG" | cut -f1))"

# compress
echo "🗜️ compressing..."
7z a "${ROOTFS_IMG}.7z" "$ROOTFS_IMG"

done
done
