# Host-Profil `nex` – Legion 5 15ACH6H (`82JU`)

Ryzen 5 5600H, RTX 3070 Laptop, 2 TB Samsung 980 PRO als `/gaming`
(`ext4`, Label `GamingDrive`). Quelle der Werte: NixOS-Config
(`xXMortiferusXx/nix-config`) plus die Anpassungen aus diesem Repo.

## Was hier liegt

| Pfad | Zweck |
|---|---|
| `settings.env` | `GPU=nvidia`, `LAPTOP=1`, `SUNSHINE=1`, `SCANNER=1`, `FAUGUS=1`, `ORCA=1`, `NOPASSWD_SUDO=1` |
| `packages.list` | NVIDIA (`nvidia-open-dkms` …), `brightnessctl`, `dkms`, Apps |
| `post.sh` | Host-Nachlauf (aktuell leer) |
| `config/usr/local/bin/game-performance` | Ersetzt den alten Performance-Wrapper: **Balanced + Legion-AI + Inhibit + Helligkeit** (Restore Balanced/80 % + SubMode 0) |
| `config/usr/local/bin/legion-ai-apply` | Root: AC-Check, Balanced, `IntelligentSubMode=1`, `nvidia-powerd` |
| `config/usr/local/bin/legion-ai-restore` | Root: `IntelligentSubMode=0` |
| `config/usr/local/bin/legion-ai-mode-setup` | Stellt DKMS-Build/-Installation fuer den laufenden Kernel sicher und laedt `legion_ai_mode` |
| `config/etc/systemd/system/legion-ai-mode-dkms.service` | Oneshot beim Boot: `legion-ai-mode-setup` |
| `config/usr/src/legion-ai-mode-1.0/` | DKMS-Quelle (`legion_ai_mode.c`, `Makefile`, `dkms.conf`) |
| `config/etc/pipewire/pipewire.conf.d/99-gc7-clock.conf` | PipeWire-Clock: 48/96/192 kHz, Default 48 kHz |
| `config/etc/pipewire/pipewire.conf.d/99-gc7-eq.conf` | **entfernt** (kein MMX-330-EQ/Pegelverlust mehr) |
| `config/etc/wireplumber/wireplumber.conf.d/90-gc7.conf` | GC7 7.1-Profil (8ch) + Voice-Sink + Mic, Suspend aus |
| `config/usr/local/bin/gc7-setup` | Setup (Login/Resume/Hotplug): 7.1-Profil, `gc7_chat` neu anlegen, Default-Sink; **Pegel bleiben unangetastet (GC7-Knopf)** |
| `config/etc/systemd/user/gc7-setup.service` | Startet `gc7-setup` beim Login |
| `config/usr/local/bin/gc7-resume` | Root: nach Resume/Replug auf GC7 warten, ggf. `gc7-reset --if-missing`, User-Setup neu starten |
| `config/usr/local/bin/gc7-check` | Read-only-Diagnose: Sink/Hardware-Pegel, Filter/EQ, Stream-Format, aktive Streams, Services |
| `config/etc/systemd/system/gc7-resume-setup.service` | Oneshot-Service fuer `gc7-resume` (durch udev/systemd-sleep angestossen) |
| `config/usr/lib/systemd/system-sleep/50-gc7-resume` | Sleep-Hook: stoesst `gc7-resume-setup.service` nach Resume asynchron an |
| `config/etc/udev/rules.d/99-gc7.rules` | GC7-Autosuspend aus + `SYSTEMD_WANTS` bei USB-Replug/Resume |
| `config/usr/local/bin/gc7-reset` | Software-Replug fuer den GC7 nach USB-Lock |
| `config/usr/local/bin/legion-conservation-mode` | Akku-Ladegrenze 60 % (UPower/Noctalia) |
| `config/etc/systemd/system/legion-conservation-mode.service` | Einmalige 60-%-Grenze beim Boot |
| `config/usr/local/bin/touchpad-toggle` | Touchpad an/aus |
| `config/usr/local/bin/dlss-swapper*` | DLSS-Swapper-Wrapper |

## Legion-AI (Windows-LLT-Referenz)

- `platform_profile` (Mainline `lenovo_wmi_gamezone`) liefert Balanced
  (weisse LED) und `custom`; `IntelligentSubMode` (WMI-Methode 57/58) setzt
  das DKMS-Modul `legion_ai_mode` (`/proc/legion_ai_mode`).
- Am Netzteil + Balanced: AI `1` -> GPU bis ~130 W, ohne AI ~115 W.
- `nvidia-powerd` bleibt aktiv; die DC-Limit-Meldungen im Journal betreffen
  den Akkupfad und aendern den AI-Weg am Netzteil nicht.
- `game-performance <spiel>` (Steam-Startoption oder Kitty) aktiviert alles
  automatisch und stellt danach Balanced/80 % + SubMode 0 wieder her.
- LLL/Custom-Fan-Kurve ist bewusst nicht installiert (optional fuer spaeter).

## GC7 / Audio

- Profil: `output:analog-surround-71+input:analog-stereo` (8ch/24 Bit,
  UAC2 Altsetting 6, Kanalmap FL FR RL RR FC LFE SL SR).
- Default-Sink: `GC7 Game (7.1)`; Voice-Sink `gc7_chat` auf `hw:<card>,1`
  fuer ChatMix; ALSA `Speaker`/`Headset` bleiben beim GC7-Knopf-Wert.
- Kein EQ mehr (MMX-330-Kette entfernt); Deinstallation der alten
  `mmx330-filters.txt`/`99-gc7-eq.conf` ist auf dem Live-System erledigt.

## `/gaming`

- `/dev/nvme1n1p1` (Samsung 980 PRO 2 TB), ext4, Label `GamingDrive`,
  UUID `b65876ef-f7d2-46cb-a927-c10ba96ffc63`, gemountet auf `/gaming`,
  fstab `rw,noatime,nofail,x-systemd.device-timeout=5`.
- Der alte leere Btrfs-Subvolume `@gaming` auf der Systemplatte ist nicht
  mehr in Benutzung.
