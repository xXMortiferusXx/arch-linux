#!/usr/bin/env bash
# Partitionierung + btrfs-Subvolumes.
# Layout: ESP (1G, FAT32) + btrfs (Rest) mit @, @home, @gaming, @snapshots,
# @var_cache, @var_tmp, @var_log. Snapper laeuft spaeter nur auf @.
# shellcheck shell=bash

PART_ESP=""
PART_ROOT=""

disk_wipe() {
  local dev="$1"
  require_cmd sgdisk
  wait_unbusy "$dev"

  # Reste eines frueheren Laufs loesen: /mnt rekursiv, dann alle Partitionen
  # des Zielgeraets (auch btrfs-Subvolume-Mounts wie /mnt/home).
  if mountpoint -q "$TARGET"; then
    umount -R "$TARGET" 2>/dev/null || true
  fi
  local part
  while read -r part; do
    [ -b "$part" ] || continue
    umount -R "$part" 2>/dev/null || true
  done < <(lsblk -nrpo NAME,TYPE "$dev" | awk '$2=="part"{print $1}')
  swapoff -a 2>/dev/null || true
  udevadm settle 2>/dev/null || true

  # Wenn noch etwas vom Ziel gemountet ist, klar abbrechen statt sgdisk zu quälen.
  if awk -v d="$dev" '$1 ~ d {found=1} END{exit !found}' /proc/mounts; then
    grep -E "$dev" /proc/mounts >&2 || true
    die "Ziel ist noch gemountet – bitte manuell aushaengen (umount -R $TARGET)"
  fi

  sgdisk --zap-all "$dev"
  sgdisk --clear \
         --new=1:0:+1G  --typecode=1:ef00 --change-name=1:ESP \
         --new=2:0:0    --typecode=2:8300 --change-name=2:ARCH \
         "$dev"
  partprobe "$dev" 2>/dev/null || true
  udevadm settle 2>/dev/null || true

  # -r (raw) ist wichtig: ohne Raw-Modus setzt lsblk Baumzeichen vor die Namen.
  local parts=() i
  for i in $(seq 1 20); do
    mapfile -t parts < <(lsblk -nrpo NAME,TYPE "$dev" | awk '$2=="part"{print $1}')
    [ "${#parts[@]}" -ge 2 ] && break
    sleep 0.5
  done
  PART_ESP="${parts[0]:-}"
  PART_ROOT="${parts[1]:-}"
  if [ ! -b "$PART_ESP" ] || [ ! -b "$PART_ROOT" ]; then
    lsblk -o NAME,SIZE,TYPE "$dev" >&2 || true
    die "Partitionen nicht erkannt ($dev)"
  fi
  ui_ok "Partitionen: $PART_ESP (ESP), $PART_ROOT (root)"
}

# Optionale Spiele-Platte formatieren (ext4). Wird nur mit --format-gaming aufgerufen.
# - ganze Platte (TYPE=disk): GPT + eine Partition, dann ext4
# - Partition (TYPE=part): diese Partition formatieren
# Aktualisiert GAMING (bei ganzer Platte auf die neue Partition) und GAMING_FSTYPE.
gaming_format() {
  require_cmd mkfs.ext4
  require_cmd sgdisk
  local dev="$GAMING" type part i
  local parts=()

  [ -b "$dev" ] || die "Kein Blockgeraet: $dev"

  if [ "$ASSUME_YES" = 0 ] && [ "${GAMING_FORMAT_CONFIRMED:-0}" != 1 ]; then
    confirm "Spiele-Platte $dev wird FORMATIERT (ext4, Label $GAMING_LABEL) - alle Daten gehen verloren. Fortfahren?"
  fi

  # Nichts von der Platte gemountet lassen
  while read -r part; do
    [ -b "$part" ] || continue
    umount -R "$part" 2>/dev/null || true
  done < <(lsblk -nrpo NAME "$dev" 2>/dev/null)
  umount -R "$dev" 2>/dev/null || true
  swapoff -a 2>/dev/null || true
  udevadm settle 2>/dev/null || true

  type="$(lsblk -dno TYPE "$dev" 2>/dev/null | head -n1)"
  if [ "$type" = "disk" ]; then
    # Ganze Platte: GPT + eine Partition (ext4)
    wait_unbusy "$dev"
    sgdisk --zap-all "$dev"
    sgdisk --clear \
           --new=1:0:0 --typecode=1:8300 --change-name=1:"$GAMING_LABEL" \
           "$dev"
    partprobe "$dev" 2>/dev/null || true
    udevadm settle 2>/dev/null || true
    for i in $(seq 1 20); do
      mapfile -t parts < <(lsblk -nrpo NAME,TYPE "$dev" | awk '$2=="part"{print $1}')
      [ "${#parts[@]}" -ge 1 ] && break
      sleep 0.5
    done
    part="${parts[0]:-}"
    if [ ! -b "$part" ]; then
      lsblk -o NAME,SIZE,TYPE "$dev" >&2 || true
      die "Partition auf $dev nicht erkannt"
    fi
    dev="$part"
    GAMING="$part"
  fi

  wipefs -a "$dev" >/dev/null 2>&1 || true
  mkfs.ext4 -F -L "$GAMING_LABEL" "$dev"
  udevadm settle 2>/dev/null || true
  GAMING_FSTYPE="$(blkid -s TYPE -o value "$dev" 2>/dev/null || echo ext4)"
  ui_ok "Spiele-Platte formatiert: $dev (ext4, Label $GAMING_LABEL)"
}

disk_mkfs() {
  require_cmd mkfs.fat
  require_cmd mkfs.btrfs

  mkfs.fat -F32 -n ESP "$PART_ESP"
  mkfs.btrfs -f -L ARCH "$PART_ROOT"

  mount "$PART_ROOT" /mnt
  # @gaming nur anlegen, wenn keine vorhandene Spiele-Platte genutzt wird
  local sv subvols=(@ @home @snapshots @var_cache @var_tmp @var_log)
  if [ -z "${GAMING:-}" ]; then
    subvols+=(@gaming)
  fi
  for sv in "${subvols[@]}"; do
    btrfs subvolume create "/mnt/$sv"
  done
  umount /mnt

  mount_target
  ui_ok "Subvolumes angelegt"
}

mount_target() {
  local opts="compress=zstd:3,noatime"

  mount -o "subvol=@,$opts" "$PART_ROOT" /mnt
  mkdir -p /mnt/{home,gaming,.snapshots,var/cache,var/tmp,var/log,boot,etc}
  mount -o "subvol=@home,$opts"       "$PART_ROOT" /mnt/home
  # Spiele-Platte: vorhandenes Dateisystem (z. B. ext4) bleibt unangetastet.
  if [ -n "${GAMING:-}" ]; then
    mount "$GAMING" /mnt/gaming
  else
    mount -o "subvol=@gaming,$opts"   "$PART_ROOT" /mnt/gaming
  fi
  mount -o "subvol=@snapshots,$opts"  "$PART_ROOT" /mnt/.snapshots
  mount -o "subvol=@var_cache,$opts"  "$PART_ROOT" /mnt/var/cache
  mount -o "subvol=@var_tmp,$opts"    "$PART_ROOT" /mnt/var/tmp
  mount -o "subvol=@var_log,$opts"    "$PART_ROOT" /mnt/var/log
  # pacstrap/filesystem erwartet /var/tmp als welt-schreibbares Sticky-Dir
  # (1777). Das Subvolume-Root kommt sonst mit 755 aus mkfs.
  chmod 1777 /mnt/var/tmp
  mount "$PART_ESP" /mnt/boot
}
