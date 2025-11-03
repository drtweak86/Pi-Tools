#!/usr/bin/env bash
# Usage: sudo bash verify-stick.sh /dev/sdX [ROOT_LABEL] [BOOT_LABEL]
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root"; exit 1; }
DISK="${1:-}"; ROOT_LABEL="${2:-PI_RECOVERY}"; BOOT_LABEL="${3:-BOOT_REC}"
[[ -b "$DISK" ]] || { echo "Not a block device: $DISK"; exit 1; }

echo "[*] Partitions:"; lsblk -o NAME,SIZE,FSTYPE,LABEL,MOUNTPOINT "$DISK" || true

BOOT_PART=""; ROOT_PART=""
for p in $(lsblk -nr -o PATH,TYPE "$DISK" | awk '$2=="part"{print $1}'); do
  t="$(blkid -s TYPE -o value "$p" || true)"
  case "$t" in vfat|fat|fat16|fat32) BOOT_PART="$p";; ext4|ext3|ext2) ROOT_PART="$p";; esac
done
[[ -n "$BOOT_PART" && -n "$ROOT_PART" ]] || { echo "Cannot find boot/root"; exit 1; }

echo "Boot label: $(blkid -s LABEL -o value "$BOOT_PART") (expect $BOOT_LABEL)"
echo "Root label: $(blkid -s LABEL -o value "$ROOT_PART") (expect $ROOT_LABEL)"

mkdir -p /mnt/v-root /mnt/v-boot
mount "$ROOT_PART" /mnt/v-root
mount "$BOOT_PART" /mnt/v-boot
trap 'umount /mnt/v-boot 2>/dev/null; umount /mnt/v-root 2>/dev/null' EXIT

echo "[*] cmdline.txt:"
grep -o 'root=[^ ]*' /mnt/v-boot/cmdline.txt || echo "[!] no root= entry"
grep -q "root=LABEL=$ROOT_LABEL" /mnt/v-boot/cmdline.txt && echo "OK root label" || echo "[!] wrong root= entry"

echo "[*] /etc/fstab:"
grep -E '^[^#]' /mnt/v-root/etc/fstab | sed 's/^/  /'
grep -q "LABEL=$ROOT_LABEL" /mnt/v-root/etc/fstab && echo "OK / by label" || echo "[!] / not by label"
grep -q "LABEL=$BOOT_LABEL" /mnt/v-root/etc/fstab && echo "OK /boot by label" || echo "[!] /boot not by label"

echo "✅ Verify finished."
