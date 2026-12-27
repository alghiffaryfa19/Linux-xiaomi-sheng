#!/usr/bin/env bash
set -euo pipefail

REPO="${SHENG_PKG_REPO:-alghiffaryfa19/Linux-xiaomi-sheng}"
TAG="${SHENG_PKG_TAG:-sheng-packages-latest}"
BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"
TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

if [ "$(id -u)" -ne 0 ]; then
  echo "Jalankan sebagai root: sudo bash $0"
  exit 1
fi

echo "=========================================================="
echo "  Xiaomi Pad 6S Pro (sheng) Device Support & Iris VA-API"
echo "=========================================================="

echo "[1/3] Mengunduh paket .deb dari ${REPO} (${TAG})..."
curl -fL --progress-bar -o "$TMP_DIR/xiaomi-sheng-device-support_arm64.deb" \
  "${BASE_URL}/xiaomi-sheng-device-support_arm64.deb"
curl -fL --progress-bar -o "$TMP_DIR/libva-v4l2-iris_arm64.deb" \
  "${BASE_URL}/libva-v4l2-iris_arm64.deb"

echo "[2/3] Memasang paket lewat apt..."
apt-get update
apt-get install -y --reinstall -o Dpkg::Options::="--force-overwrite" \
  "$TMP_DIR/xiaomi-sheng-device-support_arm64.deb" \
  "$TMP_DIR/libva-v4l2-iris_arm64.deb"

echo "[3/3] Verifikasi Qualcomm Iris VA-API & service perangkat..."
systemctl is-enabled nanosic-keyboard-bind.service bootmac-fix-bluetooth.service sheng-suspend-tuning.service sheng-swapfile.service 2>/dev/null || true
if command -v iris-device-check >/dev/null 2>&1; then
  iris-device-check || true
fi

echo ""
echo "✅ Selesai! Reboot sekali agar semua konfigurasi ALSA/udev/BT/Iris aktif penuh."
