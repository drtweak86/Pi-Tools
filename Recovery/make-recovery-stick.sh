#!/usr/bin/env bash
# Usage: sudo bash make-recovery-stick.sh /dev/sdX [ROOT_LABEL] [BOOT_LABEL] [HOSTNAME]
set -euo pipefail
[[ $EUID -eq 0 ]] || { echo "Run as root"; exit 1; }
DEST="${1:-}"; ROOT_LABEL="${2:-PI_RECOVERY}"; BOOT_LABEL="${3:-BOOT_REC}"; NEWHOST="${4:-PiRecovery}"
[[ -b "$DEST" ]] || { echo "Target block device not found: $DEST"; exit 1; }

need(){ command -v "$1" >/dev/null 2>&1 || { echo "Missing $1"; exit 1; }; }
need lsblk; need blkid; need sed; need awk; need partprobe; need mount; need umount; need e2label
FATLBL=""; for c in fatlabel dosfslabel mlabel; do command -v "$c" >/dev/null 2>&1 && FATLBL="$c" && break; done
[[ -n "$FATLBL" ]] || { echo "Install dosfstools or mtools"; exit 1; }

# Pick cloner (ddrescue if present)
if command -v ddrescue >/dev/null 2>&1; then CLONE="ddrescue -f -v"
elif command -v gddrescue >/dev/null 2>&1; then CLONE="gddrescue -f -v"
else CLONE="dd bs=4M status=progress conv=fsync"; fi

SRC_ROOT="$(findmnt -no SOURCE /)"; [[ -n "$SRC_ROOT" ]] || { echo "No root source"; exit 1; }
SRC_DISK="/dev/$(lsblk -no PKNAME "$SRC_ROOT")"
[[ -b "$SRC_DISK" ]] || { echo "No source disk"; exit 1; }
[[ "$(readlink -f "$SRC_DISK")" != "$(readlink -f "$DEST")" ]] || { echo "Dest equals source"; exit 1; }

echo "Source: $SRC_DISK  ->  Target: $DEST"
lsblk -o NAME,SIZE,MODEL,TYPE "$SRC_DISK" "$DEST" || true
read -rp "Type YES to erase and clone: " y; [[ "$y" == "YES" ]] || { echo "Aborted"; exit 1; }

# Unmount any target partitions
while read -r p mp; do [[ -n "${mp}" ]] && umount -f "$p" || true; done < <(lsblk -ln -o PATH,MOUNTPOINT "$DEST")

# Clone whole disk
if [[ "$CLONE" == dd* ]]; then eval "$CLONE if=$SRC_DISK of=$DEST"; else eval "$CLONE $SRC_DISK $DEST /tmp/clone.log"; fi
sync; partprobe "$DEST" || true; sleep 2

# Identify target partitions by FS type
BOOT_PART=""; ROOT_PART=""
for p in $(lsblk -nr -o PATH,TYPE "$DEST" | awk '$2=="part"{print $1}'); do
  t="$(blkid -s TYPE -o value "$p" || true)"
  case "$t" in vfat|fat|fat16|fat32) BOOT_PART="$p";; ext4|ext3|ext2) ROOT_PART="$p";; esac
done
[[ -n "$BOOT_PART" && -n "$ROOT_PART" ]] || { echo "Cannot identify boot/root partitions"; exit 1; }

# Mount target
mkdir -p /mnt/rec-root /mnt/rec-boot
mount "$ROOT_PART" /mnt/rec-root
mount "$BOOT_PART" /mnt/rec-boot
trap 'umount /mnt/rec-boot 2>/dev/null; umount /mnt/rec-root 2>/dev/null' EXIT

# Labels
e2label "$ROOT_PART" "$ROOT_LABEL"
case "$FATLBL" in
  fatlabel|dosfslabel) "$FATLBL" "$BOOT_PART" "$BOOT_LABEL" ;;
  mlabel) mlabel -i "$BOOT_PART" ::$BOOT_LABEL ;;
esac

# Patch cmdline.txt -> root=LABEL=
CMDLINE="/mnt/rec-boot/cmdline.txt"
if [[ -f "$CMDLINE" ]]; then
  sed -i -E 's#\<(root=[^ ]+)##g' "$CMDLINE"; sed -i -E 's#  +# #g' "$CMDLINE"
  echo -n " root=LABEL=$ROOT_LABEL rootwait" >> "$CMDLINE"
else
  echo "console=tty1 root=LABEL=$ROOT_LABEL rootwait" > "$CMDLINE"
fi

# Patch fstab -> LABELs
FSTAB="/mnt/rec-root/etc/fstab"
if [[ -f "$FSTAB" ]]; then
  sed -i -E "s#^(UUID|PARTUUID)=[^[:space:]]+[[:space:]]+/[[:space:]]+#LABEL=$ROOT_LABEL  / #g" "$FSTAB" || true
  sed -i -E "s#^(UUID|PARTUUID)=[^[:space:]]+[[:space:]]+/boot[[:space:]]+#LABEL=$BOOT_LABEL  /boot #g" "$FSTAB" || true
fi

# Hostname
echo "$NEWHOST" > /mnt/rec-root/etc/hostname
sed -i -E "s/127\.0\.1\.1[[:space:]].*/127.0.1.1\t$NEWHOST/" /mnt/rec-root/etc/hosts || true

sync
umount /mnt/rec-boot; umount /mnt/rec-root
trap - EXIT
echo "✅ Done. Boot from the stick (ROOT=$ROOT_LABEL, BOOT=$BOOT_LABEL, host=$NEWHOST)."
