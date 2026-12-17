# Installer – Entscheidungen und Ablauf

## Grundsatz

- **UEFI only** (kein BIOS-Boot im Zielsystem).
- **btrfs** mit getrennten Subvolumes; Snapper nur auf `/`.
- **GRUB (UEFI)** als Bootloader – wegen `grub-btrfs` (Snapshot-Booteintraege).
  Zusaetzlich `\EFI\BOOT\BOOTX64.EFI` als Fallback ohne NVRAM-Eintrag.
- **Kein LUKS** in v1 (spaeter optional).
- **zram** statt Swap-Partition.
- **Kein Flatpak** im Basissystem; Gaming-Stack nativ.

## Subvolumes

| Subvolume | Mount | Snapper |
|---|---|---|
| `@` | `/` | ✅ (`snapper -c root`) |
| `@home` | `/home` | ❌ |
| `@gaming` | `/gaming` | ❌ (entfaellt bei vorhandener Spiele-Platte) |
| `@snapshots` | `/.snapshots` | – |
| `@var_cache` | `/var/cache` | ❌ |
| `@var_tmp` | `/var/tmp` | ❌ |
| `@var_log` | `/var/log` | ❌ |

Snapper snapshottet nur das Subvolume mit Config – alles separat Gemountete ist
automatisch ausgenommen.

### Spiele-Platte (optional)

Interaktiv (`install-arch` ohne Argumente) listet der Picker **alle** weiteren
Platten/Partitionen (mit Dateisystem oder `leer`). Nach der Auswahl fragt er:

> `Spiele-Platte /dev/... auf ext4 formatieren (Label GamingDrive)? Alle Daten gehen verloren [j/N]`

- **j** -> Platte wird auf **ext4** mit Label **`GamingDrive`** formatiert
  (ganze Platte: GPT + eine Partition; Partition: nur diese) und nach `/gaming`
  gemountet. Kein `@gaming`-Subvolume, fstab `nofail`.
- **N / Enter** -> bestehende Platte wird nur gemountet (Dateisystem muss
  existieren; sonst Abbruch mit Hinweis).

Nicht-interaktiv: `--gaming <dev>` und zusaetzlich `--format-gaming` (Label
ueber `--gaming-label`, Default `GamingDrive`):

```bash
install-arch --host nex --disk /dev/nvme0n1 --gaming /dev/nvme1n1 --format-gaming
```

- Ganze Platte (`/dev/nvme1n1`): GPT + eine Partition, dann ext4.
- Partition (`/dev/nvme1n1p1`): nur diese Partition.
- **Alle Daten auf der Platte gehen verloren** – Rueckfrage (ausser `--yes`).
- Ohne `--format-gaming`: Verhalten wie bisher (nur mounten, kein Formatieren);
  Platte ohne Dateisystem wird abgelehnt.

### Host-DKMS `legion_ai_mode` (nex)

- Modulquelle liegt unter `hosts/nex/config/usr/src/legion-ai-mode-1.0/`
  und wird mit dem Config-Overlay nach `/usr/src` kopiert.
- `dkms` steht in `hosts/nex/packages.list`, `linux-headers` in
  `shared/packages.list`.
- `extras_services` aktiviert `legion-ai-mode-dkms.service` (falls vorhanden);
  der Oneshot baut/registriert das Modul per DKMS und laedt `legion_ai_mode`.
- `game-performance` auf `nex` ist der AI-Wrapper (Balanced + SubMode 1/0);
  `legion-ai-apply`/`legion-ai-restore` stehen fuer manuelle Aufrufe bereit.

## Ablauf (install.sh)

1. Vorpruefung: root, UEFI, Profil, Blockgeraet
2. `disk_wipe` (sgdisk, ESP 1G + btrfs) – nur der Ziel-Datentraeger
3. `disk_mkfs` (mkfs, Subvolumes, Mounts)
4. `pacstrap_base` (Basis + `hosts/<host>/packages.list`)
5. `gen_fstab`
6. `configure_base` (Zeitzone, Locale, Tastatur, Hostname, User, sudo, NetworkManager, Host-Configs)
7. `install_boot` (systemd-boot, Loader-Eintrag, mkinitcpio)
8. `install_extras` (Snapshots, NVIDIA, Desktop, Gaming, `post.sh`)
9. `set_passwords`
10. Reboot

## Fehlerverhalten

- `set -Eeuo pipefail`: jeder Fehler bricht ab.
- Destruktive Schritte nur nach `confirm`.
- `--dry-run` prueft Voraussetzungen ohne Aenderungen.

## Testschleife

```bash
./test/test-installer.sh iso [iso-datei]
# im Gast: install-arch --host nex --disk /dev/vda [--gaming /dev/vdb]
./test/test-installer.sh clean
```

Abnahme Phase 0: VM bootet nach der Installation und SSH ist erreichbar.

## Offene Punkte

- Firewall (NixOS hatte `networking.firewall`; auf Arch noch nicht portiert)
- `orca-slicer-bin` (AUR) – nach dem ersten Login per `paru -S` nachziehen

- Hardware-Test auf nex (NVIDIA/PRIME, Umbriel/Noctalia, Greeter-Sync)
- Greeter-Theme-Sync: greift erst nach dem ersten Login (in der VM nicht testbar)
- Drift-Check: `pacman -Qqe` gegen `hosts/<host>/packages.list`
