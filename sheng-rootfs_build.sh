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

distro_type=$(echo "$DISTRO" | cut -d'-' -f1)
distro_variant=$(echo "$DISTRO" | cut -d'-' -f2)

if [ "$distro_type" != "debian" ]; then
    echo "Only debian supported"
    exit 1
fi

distro_version="trixie"

TIMESTAMP=$(date +"%Y%m%d_%H%M%S")

# 🔥 MULTI FLAVOUR
if [ "$distro_variant" = "macos" ]; then
    FLAVOURS=("macos-cage")
else
    FLAVOURS=("gnome-shell-mobile")
fi
BOOTMODES=("dual")

for FLAVOUR in "${FLAVOURS[@]}"; do
for MODE in "${BOOTMODES[@]}"; do

echo ""
echo "======================================"
echo "🚀 BUILD: $FLAVOUR - $MODE"
echo "======================================"

ROOTFS_IMG="${distro_type}_${distro_version}_${FLAVOUR}_${MODE}_${TIMESTAMP}.img"

rm -rf rootdir || true

truncate -s $IMAGE_SIZE "$ROOTFS_IMG"
mkfs.ext4 "$ROOTFS_IMG"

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
    wpasupplicant dbus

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
        cage seatd xwayland \
        mesa-vulkan-drivers libegl1 libgbm1 libdrm2 libwayland-client0 libwayland-egl1 libxkbcommon0 \
        pipewire pipewire-pulse pipewire-alsa wireplumber alsa-utils \
        python3 git ca-certificates iproute2 brightnessctl zram-tools \
        kbd console-setup

    # Create user with full hardware group access (DRM, input, audio, seat, network)
    chroot rootdir useradd -m -s /bin/bash "$USERNAME"
    echo "$USERNAME:$PASSWORD" | chroot rootdir chpasswd
    chroot rootdir usermod -aG sudo,video,render,audio,input,netdev "$USERNAME" || true
    chroot rootdir usermod -aG _seatd "$USERNAME" 2>/dev/null || chroot rootdir usermod -aG seat "$USERNAME" 2>/dev/null || true

    # Allow passwordless sudo for reboot/brightness/network helpers if desired
    echo "$USERNAME ALL=(ALL) NOPASSWD: /sbin/reboot, /sbin/poweroff" > "rootdir/etc/sudoers.d/90-$USERNAME-power"
    chmod 0440 "rootdir/etc/sudoers.d/90-$USERNAME-power"

    # Realtime priority headroom for ikernel UI + PipeWire audio threads (SCHED_FIFO 1..45)
    mkdir -p rootdir/etc/security/limits.d
    cat > rootdir/etc/security/limits.d/99-macos-rt.conf <<'EOF'
@video - rtprio 45
@audio - rtprio 45
@video - memlock unlimited
EOF

    # Pre-clone xnu-userspaces helper repo into /opt/xnu-userspaces
    git clone --depth 1 https://github.com/alghiffaryfa19/xnu-userspaces.git rootdir/opt/xnu-userspaces || true
    chroot rootdir chown -R "$USERNAME:$USERNAME" /opt/xnu-userspaces 2>/dev/null || true

    # Launcher: runs macOS userspace fullscreen inside lightweight Cage Wayland compositor
    cat > rootdir/usr/local/bin/start-macos-userspace <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

# Locate xnu-userspaces checkout (prefer user home, fallback /opt/xnu-userspaces)
XNU_DIR=""
for cand in "$HOME/apps/xnu-userspaces" "/opt/xnu-userspaces"; do
  if [ -x "$cand/track2-idroid-linux/run-macos-wayland.sh" ]; then
    XNU_DIR="$cand"
    break
  fi
done

if [ -z "$XNU_DIR" ]; then
  echo "ERROR: xnu-userspaces tidak ditemukan di ~/apps/xnu-userspaces atau /opt/xnu-userspaces."
  echo "Masuk ke CLI shell..."
  exec /bin/bash -l
fi

if [ ! -x "$XNU_DIR/work/runtime/bin/ikernel" ] || [ ! -d "$XNU_DIR/work/idroid-mac/root/System" ]; then
  echo "============================================================"
  echo " macOS rootfs / ikernel belum disiapkan di: $XNU_DIR/work"
  echo " Silakan siapkan work/runtime/bin/ikernel & work/idroid-mac"
  echo " lalu jalankan kembali: start-macos-userspace"
  echo "============================================================"
  exec /bin/bash -l
fi

export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
mkdir -p "$XDG_RUNTIME_DIR"
chmod 0700 "$XDG_RUNTIME_DIR"

# Start PipeWire audio daemon in user session if available
systemctl --user start pipewire.socket pipewire-pulse.socket wireplumber.service 2>/dev/null || true

# Fullscreen macOS via Cage (no GNOME overhead, ~20 MB RAM!)
export WLR_BACKENDS="${WLR_BACKENDS:-drm,libinput}"
export IDROID_GPU_BACKEND="${IDROID_GPU_BACKEND:-nativemetal}"
export IDROID_FULLSCREEN=1
exec cage -s -- "$XNU_DIR/track2-idroid-linux/run-macos-wayland.sh"
EOF
    chmod 0755 rootdir/usr/local/bin/start-macos-userspace

    # Interactive Boot Menu on tty1: choose macOS Userspace (default 5s) or Linux CLI
    cat > rootdir/usr/local/bin/macos-boot-menu <<'EOF'
#!/usr/bin/env bash
clear || true
echo "=========================================================="
echo "   Xiaomi Pad 6S Pro (sheng) — Minimal Linux / macOS"
echo "=========================================================="
echo "   [1] macOS 27 Userspace (NativeMetal + Cage)  [Default]"
echo "   [2] Linux CLI Shell (Debian Trixie ARM64)"
echo "   [3] Reboot"
echo "=========================================================="
printf "Pilih [1/2/3] (otomatis masuk macOS dalam 5 detik): "

CHOICE=""
if read -r -t 5 -n 1 CHOICE; then
  echo ""
else
  echo ""
  CHOICE="1"
fi

case "${CHOICE:-1}" in
  2|c|C)
    echo "Masuk ke Linux CLI Shell. Ketik 'start-macos-userspace' kapan saja untuk masuk macOS."
    exec /bin/bash -l
    ;;
  3|r|R)
    sudo /sbin/reboot
    ;;
  *)
    echo "Memulai macOS 27 Userspace (tanpa GNOME)..."
    exec /usr/local/bin/start-macos-userspace
    ;;
esac
EOF
    chmod 0755 rootdir/usr/local/bin/macos-boot-menu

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

    chroot rootdir systemctl enable NetworkManager seatd
    chroot rootdir systemctl set-default multi-user.target
fi

# =========================
# 💽 FSTAB (INI KUNCI)
# =========================

if [ "$MODE" = "dual" ]; then
    echo "PARTLABEL=linux / ext4 defaults,x-systemd.growfs 0 1" > rootdir/etc/fstab
else
    echo "PARTLABEL=userdata / ext4 defaults,x-systemd.growfs 0 1" > rootdir/etc/fstab
fi

# clean
chroot rootdir apt clean

# unmount
umount rootdir/dev/pts || true
umount rootdir/dev || true
umount rootdir/proc || true
umount rootdir/sys || true
umount rootdir || true

rm -rf rootdir

# uuid
tune2fs -U $FILESYSTEM_UUID "$ROOTFS_IMG"

echo "✅ DONE: $ROOTFS_IMG"

# compress
echo "🗜️ compressing..."
7z a "${ROOTFS_IMG}.7z" "$ROOTFS_IMG"

done
done
