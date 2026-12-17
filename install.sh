#!/usr/bin/env bash
# Arch-Installer – Pendant zu install.sh im NixOS-Repo.
# Ablauf: Host-Profil laden -> wipen -> pacstrap -> Basis -> Boot -> Extras.
# Bricht bei jedem Fehler ab (set -Eeuo pipefail); keine halben Installationen.
set -Eeuo pipefail

# Repo-Checkouts (und der ISO-Build) koennen mit umask 002 entstanden sein,
# dann sind Verzeichnisse im Repo 775. cp -a uebernimmt diese Modi ins
# Zielsystem und macht z. B. /usr gruppen-schreibbar - pkexec und der
# Noctalia-Greeter-Sync lehnen solche Pfade als "untrusted" ab.
umask 022

SCRIPT_VERSION="2026-11-23.1"
REPO_DIR="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"

HOST=""
DISK=""
GAMING=""
FORMAT_GAMING=0
GAMING_LABEL="GamingDrive"
DRY_RUN=0
ASSUME_YES=0

usage() {
  cat <<EOF
Arch-Installer ${SCRIPT_VERSION}

  --host <name>    Host-Profil aus hosts/<name> (z. B. nex)
  --disk <dev>     Ziel-Datentraeger (wird KOMPLETT geloescht, z. B. /dev/nvme0n1)
  --gaming <dev>   Spiele-Platte (wird nur gemountet, /gaming, bleibt erhalten)
  --format-gaming  Spiele-Platte bei der Installation formatieren (ext4; ALLE DATEN WEG!)
  --gaming-label <label>  ext4-Label fuer --format-gaming (Default: GamingDrive)
  --yes            Rueckfragen ueberspringen (nur fuer Tests)
  --dry-run        Nur pruefen, nichts veraendern
  -h, --help       Diese Hilfe

Beispiel:
  ./install.sh --host nex --disk /dev/nvme0n1
EOF
}

while [ $# -gt 0 ]; do
  case "$1" in
    --host) HOST="${2:-}"; shift 2 ;;
    --disk) DISK="${2:-}"; shift 2 ;;
    --gaming) GAMING="${2:-}"; shift 2 ;;
    --format-gaming) FORMAT_GAMING=1; shift ;;
    --gaming-label) GAMING_LABEL="${2:-}"; shift 2 ;;
    --yes) ASSUME_YES=1; shift ;;
    --dry-run) DRY_RUN=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) echo "Unbekannte Option: $1" >&2; usage; exit 2 ;;
  esac
done

# shellcheck source=lib/common.sh
. "$REPO_DIR/lib/common.sh"

require_root
require_uefi

# --- Host waehlen (falls nicht per --host) --------------------------------
pick_host() {
  local hosts=() d
  for d in "$REPO_DIR"/hosts/*/; do
    [ -d "$d" ] && hosts+=("$(basename "$d")")
  done
  [ "${#hosts[@]}" -gt 0 ] || die "keine Host-Profile unter hosts/"

  ui_title "Host waehlen"
  local i=1 h
  for h in "${hosts[@]}"; do
    printf '  %2d) %s\n' "$i" "$h"
    i=$((i + 1))
  done
  printf '\n  Auswahl [1-%d]: ' "${#hosts[@]}"
  read -r n
  case "$n" in ''|*[!0-9]*) die "ungueltige Auswahl" ;; esac
  [ "$n" -ge 1 ] && [ "$n" -le "${#hosts[@]}" ] || die "ungueltige Auswahl"
  HOST="${hosts[$((n - 1))]}"
}

# --- Ziel-Datentraeger waehlen (falls nicht per --disk) -------------------
pick_disk() {
  local devs=() names=() sizes=() models=() name size model tran
  while read -r name size model tran; do
    [ -n "$name" ] || continue
    case "$name" in
      zram*|loop*|sr*|ram*) continue ;;
    esac
    devs+=("/dev/$name"); names+=("$name"); sizes+=("$size"); models+=("$model")
  done < <(lsblk -dn -o NAME,SIZE,MODEL,TRAN | awk '{tran=$NF; $NF=""; model=""; for(i=3;i<=NF;i++) model=model (i>3?" ":"") $i; print $1, $2, model, tran}')

  [ "${#devs[@]}" -gt 0 ] || die "keine Datentraeger gefunden"

  ui_title "Ziel-Datentraeger waehlen (wird KOMPLETT geloescht)"
  local i
  for i in "${!devs[@]}"; do
    printf '  %2d) %-12s %8s  %s\n' "$((i + 1))" "${devs[$i]}" "${sizes[$i]}" "${models[$i]}"
  done
  printf '\n  Auswahl [1-%d]: ' "${#devs[@]}"
  read -r n
  case "$n" in ''|*[!0-9]*) die "ungueltige Auswahl" ;; esac
  [ "$n" -ge 1 ] && [ "$n" -le "${#devs[@]}" ] || die "ungueltige Auswahl"
  DISK="${devs[$((n - 1))]}"
}

# --- Vorhandene Spiele-Platte (optional, wird NICHT formatiert) -----------
pick_gaming() {
  local devs=() labels=() line name size fstype label type fstxt
  # lsblk -P (KEY="value"): leere Felder wie LABEL=""/FSTYPE="" bleiben
  # erhalten. Mit lsblk -ln wuerden sie wegfallen und TYPE verrutschen ->
  # NTFS-Partitionen ohne Label (z. B. Windows-Platten) fehlten im Picker.
  while IFS= read -r line; do
    name="" size="" fstype="" label="" type=""
    if [[ $line =~ ^NAME=\"([^\"]*)\" ]]; then name="${BASH_REMATCH[1]}"; fi
    if [[ $line =~ [[:space:]]SIZE=\"([^\"]*)\" ]]; then size="${BASH_REMATCH[1]}"; fi
    if [[ $line =~ [[:space:]]FSTYPE=\"([^\"]*)\" ]]; then fstype="${BASH_REMATCH[1]}"; fi
    if [[ $line =~ [[:space:]]LABEL=\"([^\"]*)\" ]]; then label="${BASH_REMATCH[1]}"; fi
    if [[ $line =~ [[:space:]]TYPE=\"([^\"]*)\" ]]; then type="${BASH_REMATCH[1]}"; fi
    [ -n "$name" ] || continue
    case "$type" in
      disk|part) ;;
      *) continue ;;
    esac
    case "$name" in
      zram*|loop*|sr*|ram*) continue ;;
    esac
    # Ziel-Datentraeger und dessen Partitionen ausschliessen
    case "/dev/$name" in
      "$DISK"|"$DISK"p[0-9]*|"$DISK"[0-9]*) continue ;;
    esac
    devs+=("/dev/$name")
    fstxt="${fstype:-leer}"
    labels+=("$(printf '%-14s %8s  %-6s %s' "/dev/$name" "$size" "$fstxt" "$label")")
  done < <(lsblk -P -o NAME,SIZE,FSTYPE,LABEL,TYPE 2>/dev/null)

  if [ "${#devs[@]}" -eq 0 ]; then
    ui_info "keine weitere Platte gefunden"
    return 0
  fi

  ui_title "Spiele-Platte waehlen (optional)"
  printf '   0) keine\n'
  local i
  for i in "${!devs[@]}"; do
    printf '  %2d) %s\n' "$((i + 1))" "${labels[$i]}"
  done
  printf '\n  Auswahl [0-%d, Enter = 0]: ' "${#devs[@]}"
  read -r n
  n="${n:-0}"
  case "$n" in ''|*[!0-9]*) die "ungueltige Auswahl" ;; esac
  [ "$n" -ge 0 ] && [ "$n" -le "${#devs[@]}" ] || die "ungueltige Auswahl"
  [ "$n" -eq 0 ] && return 0
  GAMING="${devs[$((n - 1))]}"
}

[ -n "$HOST" ] || pick_host
[ -n "$DISK" ] || pick_disk
if [ -z "$GAMING" ]; then
  pick_gaming
fi

# Interaktiv: Format-Frage (Default nein). Bei Ja: ext4 + Label $GAMING_LABEL.
GAMING_FORMAT_CONFIRMED=0
if [ -n "$GAMING" ] && [ "$FORMAT_GAMING" = 0 ] && [ "$ASSUME_YES" = 0 ]; then
  if ask_yes_no "Spiele-Platte $GAMING auf ext4 formatieren (Label $GAMING_LABEL)? Alle Daten gehen verloren"; then
    FORMAT_GAMING=1
    GAMING_FORMAT_CONFIRMED=1
  fi
fi

PROFILE="$REPO_DIR/hosts/$HOST"
[ -d "$PROFILE" ] || die "Host-Profil nicht gefunden: $PROFILE"
[ -f "$PROFILE/packages.list" ] || die "Paketliste fehlt: $PROFILE/packages.list"

# Host-Features (hosts/<host>/settings.env). Reihenfolge: erst die Datei,
# dann Defaults - sonst gewinnt immer der Default. Werte aus der Umgebung
# (z. B. SSHD=1 fuer Tests) haben Vorrang, weil settings.env ": ${VAR:=...}"
# benutzt.
if [ -f "$PROFILE/settings.env" ]; then
  # shellcheck disable=SC1090
  . "$PROFILE/settings.env"
fi
USERNAME="${USERNAME:-mortiferus}"
GPU="${GPU:-nvidia}"            # nvidia | amd | intel
SUNSHINE="${SUNSHINE:-0}"       # Game-Streaming-Host
SCANNER="${SCANNER:-1}"         # NAPS2 / sane
FLATPAK="${FLATPAK:-0}"         # Flatpak + Bazaar
LAPTOP="${LAPTOP:-1}"           # Legion-Akku-Limit
SSHD="${SSHD:-1}"               # SSH-Server (nex: aus, lion/benny: an)
I2C="${I2C:-0}"                 # ddcutil/Monitor-Helligkeit
ASM_FLAVOR="${ASM_FLAVOR:-fork}" # GameDAC-Software: fork | upstream | none
export USERNAME GPU SUNSHINE SCANNER FLATPAK LAPTOP SSHD I2C ASM_FLAVOR
[ -b "$DISK" ] || die "Kein Blockgeraet: $DISK"

# Spiele-Platte: ohne --format-gaming nur mounten, nie formatieren.
if [ -n "$GAMING" ]; then
  [ -b "$GAMING" ] || die "Kein Blockgeraet: $GAMING"
  case "$GAMING" in
    "$DISK"|"$DISK"p[0-9]*|"$DISK"[0-9]*) die "--gaming darf nicht auf dem Ziel-Datentraeger liegen" ;;
  esac
  GAMING_FSTYPE="$(blkid -s TYPE -o value "$GAMING" 2>/dev/null || true)"
  if [ "$FORMAT_GAMING" = 0 ]; then
    [ -n "$GAMING_FSTYPE" ] || die "Auf $GAMING ist kein Dateisystem - mit --format-gaming formatieren oder andere Platte waehlen"
  fi
fi

# shellcheck source=lib/disk.sh
. "$REPO_DIR/lib/disk.sh"
# shellcheck source=lib/base.sh
. "$REPO_DIR/lib/base.sh"
# shellcheck source=lib/boot.sh
. "$REPO_DIR/lib/boot.sh"
# shellcheck source=lib/extras.sh
. "$REPO_DIR/lib/extras.sh"

TARGET=/mnt

ui_title "Arch-Installer ${SCRIPT_VERSION}"
ui_kv "Host" "$HOST"
ui_kv "Ziel" "$DISK"
if [ -n "$GAMING" ]; then
  if [ "$FORMAT_GAMING" = 1 ]; then
    ui_kv "Spiele-Platte" "$GAMING (wird ext4 formatiert, Label $GAMING_LABEL)"
  else
    ui_kv "Spiele-Platte" "$GAMING ($GAMING_FSTYPE, bleibt erhalten)"
  fi
fi
ui_kv "Profil" "$PROFILE"
[ "$DRY_RUN" = 1 ] && ui_warn "DRY-RUN: es wird nichts veraendert"

if [ "$DRY_RUN" = 0 ] && [ "$ASSUME_YES" = 0 ]; then
  confirm "Datentraeger $DISK wird KOMPLETT geloescht. Fortfahren?"
fi

if [ "$DRY_RUN" = 1 ]; then
  ui_ok "Vorpruefung ok (root, UEFI, Profil, Blockgeraet)"
  exit 0
fi

# --- Phasen ---------------------------------------------------------------
ui_step "Partitionieren"
disk_wipe "$DISK"

if [ -n "$GAMING" ] && [ "$FORMAT_GAMING" = 1 ]; then
  ui_step "Spiele-Platte formatieren"
  gaming_format
fi

ui_step "Dateisystem + Subvolumes"
disk_mkfs "$DISK"

ui_step "Basis-System (pacstrap)"
pacstrap_base "$PROFILE/packages.list"

ui_step "fstab"
gen_fstab

ui_step "Grundkonfiguration"
configure_base "$HOST" "$PROFILE"

ui_step "Bootloader"
install_boot "$DISK" "$PROFILE"

ui_step "Extras (NVIDIA, Desktop, Snapshots)"
install_extras "$PROFILE"

ui_step "Passwoerter"
set_passwords

ui_rule
ui_ok "Installation fertig – Reboot und pruefen"
