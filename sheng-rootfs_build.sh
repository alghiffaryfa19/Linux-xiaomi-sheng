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
        kbd console-setup unzip \
        cmake g++ make pkg-config golang-go cargo rustc \
        libwayland-dev libxkbcommon-dev libdrm-dev libgbm-dev libegl-dev liblzma-dev zlib1g-dev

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

    # First-boot interactive setup installer: Wi-Fi -> build ikernel/fwprep/display -> download & prepare macOS rootfs
    cat > rootdir/usr/local/bin/setup-macos-userspace <<'EOF'
#!/usr/bin/env bash
set -euo pipefail

XNU_DIR="/opt/xnu-userspaces"
for cand in "$HOME/apps/xnu-userspaces" "/opt/xnu-userspaces"; do
  if [ -d "$cand/track2-idroid-linux" ]; then
    XNU_DIR="$cand"
    break
  fi
done

echo "=========================================================="
echo "   First-Boot Setup: macOS 27 Userspace (Xiaomi Pad 6S Pro)"
echo "=========================================================="
echo "Workspace: $XNU_DIR"
echo ""

# 1. Check disk space (>= 40 GiB recommended for IPSW + extracted macOS rootfs)
AVAIL_GB=$(df -BG --output=avail "$XNU_DIR" | tail -n 1 | tr -dc '0-9')
echo "[1/5] Ruang penyimpanan tersedia: ${AVAIL_GB} GB"
if [ "${AVAIL_GB:-0}" -lt 35 ]; then
  echo "PERINGATAN: Ruang kosong kurang dari 35 GB. Pastikan partisi linux sudah di-expand."
  read -r -p "Tetap lanjutkan? [y/N] " cont
  [[ "${cont:-n}" =~ ^[Yy]$ ]] || exit 1
fi

# 2. Ensure Wi-Fi / Internet connectivity
echo "[2/5] Mengecek koneksi internet..."
if ! ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
  echo "Belum tersambung internet. Membuka nmtui untuk koneksi Wi-Fi..."
  nmtui || true
  if ! ping -c 1 -W 3 1.1.1.1 >/dev/null 2>&1; then
    echo "ERROR: Koneksi internet belum tersedia. Hubungkan Wi-Fi lalu jalankan 'setup-macos-userspace' lagi."
    exit 1
  fi
fi
echo "Koneksi internet OK."

# 3. Sync repo & build ikernel (Native 0x4147) + fwprep + xnu-wayland-display
echo "[3/5] Memperbarui xnu-userspaces & build ikernel (0x4147) + fwprep + display..."
git -C "$XNU_DIR" pull --ff-only 2>/dev/null || true
mkdir -p "$XNU_DIR/work/runtime/bin" "$XNU_DIR/work/idroid/build" "$XNU_DIR/work/idroid-mac"

if [ ! -d "$XNU_DIR/upstream/iDroid/.git" ]; then
  mkdir -p "$XNU_DIR/upstream"
  git clone --depth 1 https://github.com/tiann/iDroid.git "$XNU_DIR/upstream/iDroid"
fi

if [ ! -f "$XNU_DIR/upstream/iDroid/kernel/msm_gpu.cpp" ]; then
  git -C "$XNU_DIR/upstream/iDroid" apply "$XNU_DIR/track2-idroid-linux/patches/0003-ikernel-nativemetal-direct-msm.patch"
fi

if [ ! -x "$XNU_DIR/work/runtime/bin/ikernel" ]; then
  cmake -S "$XNU_DIR/upstream/iDroid" -B "$XNU_DIR/work/idroid/build" -DCMAKE_BUILD_TYPE=Release
  cmake --build "$XNU_DIR/work/idroid/build" --target ikernel -j"$(nproc)"
  cp -f "$XNU_DIR/work/idroid/build/ikernel" "$XNU_DIR/work/runtime/bin/ikernel"
  chmod 0755 "$XNU_DIR/work/runtime/bin/ikernel"
fi

if [ ! -x "$XNU_DIR/work/runtime/bin/fwprep" ]; then
  # Ensure fwprep install.go handles all Mac* models (e.g. Mac17,9)
  sed -i 's/\*device == "MacBookAir10,1"/strings.HasPrefix(*device, "Mac")/g' "$XNU_DIR/upstream/iDroid/tools/fwprep/install.go" 2>/dev/null || true
  (cd "$XNU_DIR/upstream/iDroid" && go build -o "$XNU_DIR/work/runtime/bin/fwprep" ./tools/fwprep)
  chmod 0755 "$XNU_DIR/work/runtime/bin/fwprep"
fi

if [ ! -x "$XNU_DIR/work/runtime/bin/xnu-wayland-display" ]; then
  (cd "$XNU_DIR/crates/xnu-wayland-display" && cargo build --release)
  cp -f "$XNU_DIR/crates/xnu-wayland-display/target/release/xnu-wayland-display" "$XNU_DIR/work/runtime/bin/xnu-wayland-display"
  chmod 0755 "$XNU_DIR/work/runtime/bin/xnu-wayland-display"
fi

# 4. Download & prepare macOS rootfs (if not already present)
MAC_ROOT="$XNU_DIR/work/idroid-mac/root"
if [ ! -d "$MAC_ROOT/System" ]; then
  echo "[4/5] Menyiapkan rootfs macOS 27.2.1 (Mac17,9)..."
  echo "Masukkan URL IPSW macOS (atau path file .ipsw lokal, kosongkan untuk download otomatis via fwprep):"
  read -r -p "IPSW URL/Path [auto]: " IPSW_SRC
  if [ -n "${IPSW_SRC:-}" ]; then
    "$XNU_DIR/work/runtime/bin/fwprep" install -device Mac17,9 -root "$MAC_ROOT" -ipsw "$IPSW_SRC"
  else
    "$XNU_DIR/work/runtime/bin/fwprep" install -device Mac17,9 -root "$MAC_ROOT"
  fi
  "$XNU_DIR/work/runtime/bin/fwprep" cache -root "$MAC_ROOT"
  "$XNU_DIR/work/runtime/bin/fwprep" data -root "$MAC_ROOT"

  # Enable macOS 27 MenuBarAgent + Spotlight Apps launcher + pin Apps in Dock
  python3 - "$MAC_ROOT" <<'PY'
import pathlib, plistlib, shutil, sys
root = pathlib.Path(sys.argv[1])
orig = root / "System/Library/LaunchAgents.orig/com.apple.MenuBarAgent.plist"
dst = root / "System/Library/LaunchAgents/com.apple.MenuBarAgent.plist"
if orig.exists() and dst.exists():
    dst.chmod(0o644)
    shutil.copy2(orig, dst)
ff = root / "Library/Preferences/FeatureFlags/Domain"
ff.mkdir(parents=True, exist_ok=True)
(ff / "MenuBar.plist").write_bytes(plistlib.dumps({"MenuBarQFA": {"Enabled": True}}, fmt=plistlib.FMT_XML))
(ff / "IntelligenceFlow.plist").write_bytes(plistlib.dumps({"Campo": {"Enabled": False}}, fmt=plistlib.FMT_XML))
dock_p = root / "Users/darwin/Library/Preferences/com.apple.dock.plist"
if dock_p.exists():
    dock = plistlib.loads(dock_p.read_bytes())
    apps = dock.get("persistent-apps", [])
    if "Apps" not in [a.get("tile-data", {}).get("file-label") for a in apps]:
        apps.insert(0, {"tile-type": "file-tile", "tile-data": {"file-label": "Apps", "file-type": 41, "file-data": {"_CFURLString": "file:///System/Applications/Apps.app", "_CFURLStringType": 15}}})
        dock["persistent-apps"] = apps
        dock_p.write_bytes(plistlib.dumps(dock, fmt=plistlib.FMT_BINARY))
PY
  # Free temporary encrypted dmg archives
  find "$XNU_DIR/work/idroid-mac" -maxdepth 2 -name "*.dmg.aea" -delete 2>/dev/null || true
else
  echo "[4/5] Rootfs macOS sudah ada di $MAC_ROOT, melewati download."
fi

# 5. Check NativeAdrenoMetal-mac.bundle & helpers
echo "[5/5] Mengecek NativeAdrenoMetal.bundle & helper audio/DNS..."
if [ ! -f "$MAC_ROOT/System/Library/Extensions/NativeAdrenoMetal.bundle/Contents/MacOS/NativeAdrenoMetal" ]; then
  if [ -f "$XNU_DIR/nativemetal-mac-bundle/Contents/MacOS/NativeAdrenoMetal" ]; then
    mkdir -p "$MAC_ROOT/System/Library/Extensions"
    cp -a "$XNU_DIR/nativemetal-mac-bundle" "$MAC_ROOT/System/Library/Extensions/NativeAdrenoMetal.bundle"
    chmod 0755 "$MAC_ROOT/System/Library/Extensions/NativeAdrenoMetal.bundle/Contents/MacOS/NativeAdrenoMetal"
  else
    echo "Catatan: NativeAdrenoMetal-mac.bundle belum ditemukan."
    echo "Letakkan hasil artifact GitHub Actions (nativemetal-mac-bundle) di $XNU_DIR/nativemetal-mac-bundle"
    echo "lalu jalankan 'start-macos-userspace'."
    exit 0
  fi
fi

echo ""
echo "✅ Setup macOS selesai!"
read -r -p "Langsung masuk ke macOS 27 Userspace sekarang? [Y/n] " go
if [[ ! "${go:-y}" =~ ^[Nn]$ ]]; then
  exec /usr/local/bin/start-macos-userspace
fi
EOF
    chmod 0755 rootdir/usr/local/bin/setup-macos-userspace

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
  echo " macOS userspace belum terpasang di $XNU_DIR/work."
  echo "============================================================"
  read -r -p "Jalankan First-Boot Setup (download & instal macOS) sekarang? [Y/n] " run_setup
  if [[ ! "${run_setup:-y}" =~ ^[Nn]$ ]]; then
    exec /usr/local/bin/setup-macos-userspace
  fi
  echo "Masuk ke CLI shell. Ketik 'setup-macos-userspace' kapan saja untuk instal."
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
echo "   [3] First-Boot Setup / Install macOS"
echo "   [4] Reboot"
echo "=========================================================="
printf "Pilih [1/2/3/4] (otomatis masuk macOS dalam 5 detik): "

CHOICE=""
if read -r -t 5 -n 1 CHOICE; then
  echo ""
else
  echo ""
  CHOICE="1"
fi

case "${CHOICE:-1}" in
  2|c|C)
    echo "Masuk ke Linux CLI Shell. Ketik 'start-macos-userspace' atau 'setup-macos-userspace' kapan saja."
    exec /bin/bash -l
    ;;
  3|s|S)
    exec /usr/local/bin/setup-macos-userspace
    ;;
  4|r|R)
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
