#!/usr/bin/env bash
# Host-Extras: Snapshots, NVIDIA/PRIME, Desktop (Umbriel/Noctalia), Gaming.
# shellcheck shell=bash

TARGET=${TARGET:-/mnt}

install_extras() {
  local profile="$1"

  extras_chaotic
  extras_snapshots "$profile"
  extras_btrfs
  case "${GPU:-nvidia}" in
    nvidia) extras_nvidia "$profile" ;;
    intel)  extras_graphics_intel ;;
    *)      extras_graphics_amd ;;
  esac
  extras_desktop "$profile"
  extras_gaming "$profile"
  if [ "${SUNSHINE:-0}" = 1 ]; then
    extras_sunshine
  fi
  extras_system
  extras_apps
  extras_services
  extras_keyring
  if [ "${FLATPAK:-0}" = 1 ]; then
    extras_flatpak
  fi

  if [ -x "$profile/post.sh" ]; then
    ui_step "Host-Post-Skript"
    "$profile/post.sh" "$TARGET" "${REPO_DIR:-.}"
  fi

  extras_snap_pac
}

# snap-pac zuletzt: sein pacman-Hook braucht snapperd (DBus), das im chroot
# nicht laeuft. Mit leerem hookdir installieren, damit der Hook nicht feuert.
extras_snap_pac() {
  ui_step "snap-pac"
  # Leerer Hookdir, damit snap-pacs post-transaction-Hook nicht feuert
  # (snapperd/DBus fehlt im chroot). Pfad ausserhalb /tmp: arch-chroot kann
  # /tmp ueberdecken.
  install -d "$TARGET/etc/pacman-hooks-off"
  if ! arch-chroot "$TARGET" pacman -S --needed --noconfirm --hookdir /etc/pacman-hooks-off snap-pac; then
    ui_warn "snap-pac mit leerem hookdir fehlgeschlagen – installiere ohne"
    arch-chroot "$TARGET" pacman -S --needed --noconfirm snap-pac \
      || die "snap-pac nicht installierbar"
  fi
  rm -rf "$TARGET/etc/pacman-hooks-off"
  ui_ok "snap-pac installiert (Pre/Post-Snapshots ab dem ersten Boot)"
}

# snapper nur fuer @ (System). /home, /gaming und /var/* sind eigene
# Subvolumes und damit automatisch ausgenommen.
#
# Zwei Eigenheiten von snapper auf Arch:
#   1) create-config legt .snapshots selbst an -> scheitert, weil unser
#      @snapshots-Subvolume bereits unter /.snapshots gemountet ist. Also
#      create-config versuchen (Fehler ignorieren) und die Config schreiben.
#   2) /etc/conf.d/snapper (SNAPPER_CONFIGS) ist Pflicht: ohne Registrierung
#      findet die CLI keine Config ("Konfiguration Root ist nicht vorhanden")
#      und die systemd-Timer laufen leer.
# Chaotic-AUR einbinden (Keyring + Mirrorlist). Wird von Desktop und
# snapper-support gebraucht.
extras_chaotic() {
  ui_step "chaotic-aur"
  arch-chroot "$TARGET" pacman-key --recv-key 3056513887B78AEB --keyserver keyserver.ubuntu.com >/dev/null 2>&1 \
    || die "chaotic-aur: Key nicht abrufbar"
  arch-chroot "$TARGET" pacman-key --lsign-key 3056513887B78AEB >/dev/null 2>&1 \
    || die "chaotic-aur: Key nicht signierbar"
  arch-chroot "$TARGET" pacman -U --noconfirm \
    'https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-keyring.pkg.tar.zst' \
    'https://cdn-mirror.chaotic.cx/chaotic-aur/chaotic-mirrorlist.pkg.tar.zst' >/dev/null \
    || die "chaotic-aur: keyring/mirrorlist nicht installierbar"
  if ! grep -q '^\[chaotic-aur\]' "$TARGET/etc/pacman.conf"; then
    printf '\n[chaotic-aur]\nInclude = /etc/pacman.d/chaotic-mirrorlist\n' >> "$TARGET/etc/pacman.conf"
  fi
  arch-chroot "$TARGET" pacman -Sy --noconfirm >/dev/null
  ui_ok "chaotic-aur eingebunden"
}

extras_snapshots() {
  ui_step "Snapshots (snapper)"

  arch-chroot "$TARGET" snapper --no-dbus create-config / </dev/null >/dev/null 2>&1 || true

  install -d -m 755 "$TARGET/etc/snapper/configs"
  cat > "$TARGET/etc/snapper/configs/root" <<'CFG'
SUBVOLUME="/"
FSTYPE="btrfs"
QGROUP=""
SPACE_LIMIT="0.5"
FREE_LIMIT="0.2"
ALLOW_USERS=""
ALLOW_GROUPS="wheel"
SYNC_ACL="no"
BACKGROUND_COMPARISON="yes"
NUMBER_CLEANUP="yes"
NUMBER_MIN_AGE="1800"
NUMBER_LIMIT="10"
NUMBER_LIMIT_IMPORTANT="5"
TIMELINE_CREATE="no"
TIMELINE_CLEANUP="yes"
TIMELINE_MIN_AGE="3600"
TIMELINE_LIMIT_HOURLY="10"
TIMELINE_LIMIT_DAILY="10"
TIMELINE_LIMIT_WEEKLY="0"
TIMELINE_LIMIT_MONTHLY="0"
TIMELINE_LIMIT_QUARTERLY="0"
TIMELINE_LIMIT_YEARLY="0"
EMPTY_PRE_POST_CLEANUP="yes"
EMPTY_PRE_POST_MIN_AGE="3600"
CFG

  install -d -m 755 "$TARGET/etc/conf.d"
  cat > "$TARGET/etc/conf.d/snapper" <<'CONF'
# Registrierung der snapper-Configs (von snapper-CLI und -Timern gelesen)
SNAPPER_CONFIGS="root"
CONF

  arch-chroot "$TARGET" systemctl enable snapper-cleanup.timer
  # Mirrorliste nach Rate sortieren (config in shared/config/etc/xdg/reflector,
  # Boot-Drop-in 3 min in shared/config/etc/systemd/system/reflector.timer.d)
  arch-chroot "$TARGET" systemctl enable reflector.timer >/dev/null 2>&1 \
    || ui_warn "reflector.timer nicht aktivierbar"
  arch-chroot "$TARGET" systemctl disable snapper-timeline.timer >/dev/null 2>&1 || true

  # Snapshot-Booteintraege: grub-btrfs baut das GRUB-Menue, snapper-support
  # (chaotic) liefert den passenden Path/Service dafuer.
  arch-chroot "$TARGET" pacman -S --needed --noconfirm grub-btrfs snapper-support \
    || die "grub-btrfs/snapper-support nicht installierbar"
  # Nur der Daemon regeneriert das Menue: grub-btrfs-snapper.path wuerde
  # parallel dieselbe Datei (/boot/grub/grub-btrfs.cfg) schreiben. Ergebnis
  # auf benny (2026-11-26): "mv: cannot stat ... grub-btrfs.cfg" und eine
  # fehlgeschlagene Unit, direkt nach jedem Snapshot (pacman/paru).
  arch-chroot "$TARGET" systemctl enable grub-btrfsd.service
  arch-chroot "$TARGET" systemctl disable grub-btrfs-snapper.path >/dev/null 2>&1 || true

  ui_ok "snapper: / (NUMBER_LIMIT=10), grub-btrfs (Snapshot-Booteintraege)"
}

# Btrfs-Wartung (Pendant zu modules/system/btrfs.nix im NixOS-Repo):
#   - Scrub monatlich: btrfs-scrub@.timer kommt von btrfs-progs
#   - Balance woechentlich: -d usage=5, nice 19, idle I/O
#   - fstrim woechentlich (services.fstrim)
# Ein Pool mit Subvolumes (@, @home, @gaming, ...) -> eine Instanz fuer "/".
extras_btrfs() {
  ui_step "Btrfs-Wartung (Scrub/Balance/TRIM)"
  arch-chroot "$TARGET" systemctl enable btrfs-scrub@-.timer \
    || die "btrfs-scrub@-.timer nicht aktivierbar"

  cat > "$TARGET/etc/systemd/system/btrfs-balance.service" <<'EOF'
[Unit]
Description=BTRFS Balance auf /
After=btrfs-scrub@-.service
Conflicts=shutdown.target sleep.target
Before=shutdown.target sleep.target

[Service]
Type=oneshot
Nice=19
IOSchedulingClass=idle
# nur schwach belegte Chunks umpacken (kein Voll-Balance)
ExecStart=/usr/bin/btrfs balance start -dusage=5 /
EOF

  cat > "$TARGET/etc/systemd/system/btrfs-balance.timer" <<'EOF'
[Unit]
Description=Woechentlicher BTRFS Balance Timer auf /

[Timer]
OnCalendar=weekly
AccuracySec=1d
Persistent=true

[Install]
WantedBy=timers.target
EOF

  arch-chroot "$TARGET" systemctl enable btrfs-balance.timer \
    || die "btrfs-balance.timer nicht aktivierbar"
  arch-chroot "$TARGET" systemctl enable fstrim.timer \
    || ui_warn "fstrim.timer nicht aktivierbar"

  ui_ok "btrfs: Scrub monatlich, Balance woechentlich, fstrim woechentlich"
}

# NVIDIA (offene Module) + PRIME-Offload + Dynamic Boost.
extras_nvidia() {
  ui_step "NVIDIA/PRIME"
  # Session-Variablen stehen in hosts/<host>/config/etc/environment
  # VRAM-Heap-Fix fuer Electron-/GPU-Apps (GLVidHeapReuseRatio=0)
  install -d "$TARGET/etc/nvidia/nvidia-application-profiles-rc.d"
  cat > "$TARGET/etc/nvidia/nvidia-application-profiles-rc.d/50-vram-fix.json" <<'EOF'
{
  "rules": [
    { "pattern": { "feature": "procname", "matches": "umbriel" }, "profile": "No VidMem Reuse" },
    { "pattern": { "feature": "procname", "matches": "steamwebhelper" }, "profile": "No VidMem Reuse" },
    { "pattern": { "feature": "procname", "matches": "Discord" }, "profile": "No VidMem Reuse" },
    { "pattern": { "feature": "procname", "matches": "vesktop" }, "profile": "No VidMem Reuse" },
    { "pattern": { "feature": "procname", "matches": "heroic" }, "profile": "No VidMem Reuse" }
  ],
  "profiles": [
    { "name": "No VidMem Reuse", "settings": [ { "key": "GLVidHeapReuseRatio", "value": 0 } ] }
  ]
}
EOF

  # Dynamic Boost (115 -> 130 W)
  arch-chroot "$TARGET" systemctl enable nvidia-powerd

  # Offload-Wrapper: setzt zusaetzlich VK_DRIVER_FILES, damit der Vulkan-Loader
  # die dGPU nimmt (NVIDIA bringt hier keine Layer mit).
  cat > "$TARGET/usr/local/bin/nvidia-offload" <<'EOF'
#!/bin/sh
export __NV_PRIME_RENDER_OFFLOAD=1
export __NV_PRIME_RENDER_OFFLOAD_PROVIDER=NVIDIA-G0
export __GLX_VENDOR_LIBRARY_NAME=nvidia
export __VK_LAYER_NV_optimus=NVIDIA_only
export VK_DRIVER_FILES=/usr/share/vulkan/icd.d/nvidia_icd.json
exec "$@"
EOF
  chmod 755 "$TARGET/usr/local/bin/nvidia-offload"

  ui_ok "NVIDIA: Env, VRAM-Profile, nvidia-powerd, nvidia-offload"
}

# AMD-Grafik (Pendant zu modules/hardware/amdgpu.nix): Mesa/RADV kommt aus
# der Paketliste, hier nur die Umgebung fuer VA-API/VDPAU.
extras_graphics_amd() {
  ui_step "Grafik (AMD/radeonsi)"
  # Session-Variablen (radeonsi, Cursor, Qt-Theme) stehen in
  # hosts/<host>/config/etc/environment; Mesa/RADV kommt aus shared.
  ui_ok "AMD: Mesa/RADV aus Paketliste, Env aus Host-Config"
}

# Intel-Grafik (Pendant zu modules/hardware/intel-ivy.nix): Mesa/ANV/i965
# kommen aus der Host-Paketliste, hier nur die Kontrolle.
extras_graphics_intel() {
  ui_step "Grafik (Intel/i965)"
  # Gen7 (Ivy Bridge): vulkan-intel (ANV) + libva-intel-driver (i965) stehen in
  # hosts/<host>/packages.list, LIBVA_DRIVER_NAME=i965 in der Host-Config.
  if arch-chroot "$TARGET" pacman -Qq vulkan-intel libva-intel-driver >/dev/null 2>&1; then
    ui_ok "Intel: ANV (Vulkan) + i965 (VA-API) installiert"
  else
    ui_warn "Intel: vulkan-intel/libva-intel-driver fehlen in packages.list"
  fi
}

# Chaotic-AUR + Umbriel/Noctalia/Greeter + greetd.
extras_desktop() {
  ui_step "Desktop (chaotic-aur, Umbriel/Noctalia)"

  # greetd kommt erst hier: sein Provider (greetd-greeter) liefert
  # noctalia-greeter-git aus chaotic - im pacstrap-Schritt gaebe es sonst
  # eine pacman-Rueckfrage nach einem fremden Greeter.
  arch-chroot "$TARGET" pacman -S --needed --noconfirm \
    greetd umbriel-git noctalia-git noctalia-greeter-git xdg-desktop-portal-umbriel-git \
    || die "Desktop-Pakete (chaotic) nicht installierbar"

  # Greeter-User + greetd (User explizit anlegen, Fehler nicht verschlucken)
  if ! arch-chroot "$TARGET" id greeter >/dev/null 2>&1; then
    arch-chroot "$TARGET" groupadd --system greeter
    arch-chroot "$TARGET" useradd --system -g greeter -d /var/lib/noctalia-greeter -s /usr/bin/nologin greeter
  fi
  arch-chroot "$TARGET" id greeter >/dev/null 2>&1 || die "greeter-User konnte nicht angelegt werden"
  # Das greetd-Paket legt den User teils mit HOME=/ an. Dann versucht der
  # Keyring im Greeter-Session "unable to create keyring dir:
  # /.local/share/keyrings". Home auch bei bestehendem User korrigieren.
  arch-chroot "$TARGET" usermod -d /var/lib/noctalia-greeter -s /usr/bin/nologin greeter
  install -d -o 0 -g 0 -m 755 "$TARGET/etc/greetd"
  cat > "$TARGET/etc/greetd/config.toml" <<'EOF'
[terminal]
vt = 1

[default_session]
command = "noctalia-greeter-session"
user = "greeter"
EOF

  # Greeter-Config (deutsche Tastatur, keine Uhr)
  install -d -o 0 -g 0 -m 755 "$TARGET/etc"
  cat > "$TARGET/etc/noctalia-greeter.toml" <<'EOF'
[keyboard]
layout = "de"

[appearance]
password_style = "random"

[clock]
enabled = false
EOF
  install -d -m 750 "$TARGET/var/lib/noctalia-greeter"
  arch-chroot "$TARGET" chown -R greeter:greeter /var/lib/noctalia-greeter

  # Der Greeter liest seine Config aus /var/lib/noctalia-greeter/greeter.toml
  # (wie im NixOS-Modul); /etc ist nur die Quelle.
  install -m 644 "$TARGET/etc/noctalia-greeter.toml" "$TARGET/var/lib/noctalia-greeter/greeter.toml"
  arch-chroot "$TARGET" chown greeter:greeter /var/lib/noctalia-greeter/greeter.toml

  # Avatar fuer den Greeter: ~/.face kommt aus dem Host-Profil (home/.face).
  # Der Greeter laeuft als User greeter und braucht Execute-Recht auf $HOME
  # (Pendant zu setfacl u:greeter:x in modules/home/*/config.nix).
  local username="${USERNAME:-mortiferus}"
  if [ -f "$TARGET/home/$username/.face" ]; then
    # setfacl im Ziel (acl gehoert dort zur Basis; im Live-ISO fehlt es)
    arch-chroot "$TARGET" setfacl -m u:greeter:x,m::r-x "/home/$username" \
      || ui_warn "setfacl fuer /home/$username fehlgeschlagen"

    # AccountsService braucht das Icon explizit (nicht nur ~/.face), sonst
    # zeigt der Greeter das Standard-Symbol.
    install -d -m 755 "$TARGET/var/lib/AccountsService/icons"
    install -d -m 700 "$TARGET/var/lib/AccountsService/users"
    install -m 644 "$TARGET/home/$username/.face" \
      "$TARGET/var/lib/AccountsService/icons/$username"
    cat > "$TARGET/var/lib/AccountsService/users/$username" <<EOF
[User]
Icon=/var/lib/AccountsService/icons/$username
SystemAccount=false
EOF
    chmod 600 "$TARGET/var/lib/AccountsService/users/$username"
    ui_ok "Avatar fuer den Greeter gesetzt (AccountsService)"
  fi

  arch-chroot "$TARGET" systemctl enable greetd
  arch-chroot "$TARGET" systemctl set-default graphical.target

  # Wie NixOS: kein Getty auf tty1. Sonst zieht systemd beim Session-Wechsel
  # den Login-Prompt auf tty1 hoch und die Textkonsole blitzt kurz auf.
  arch-chroot "$TARGET" systemctl disable getty@tty1.service >/dev/null 2>&1 || true
  arch-chroot "$TARGET" systemctl mask getty@tty1.service autovt@tty1.service >/dev/null 2>&1 || true

  # Passwortloser Greeter-Sync (Pendant zu passwordlessSyncUsers in NixOS):
  # legt die eng gefasste Polkit-Regel fuer genau diesen Benutzer an. Braucht
  # root und ein vertrauenswuerdiges /usr (Rechte-Normalisierung in base.sh).
  if arch-chroot "$TARGET" noctalia-greeter passwordless-sync enable "$username"; then
    ui_ok "Greeter-Sync ohne Passwortabfrage aktiviert"
  else
    ui_warn "passwordless-sync nicht aktiviert - nach dem ersten Login: sudo noctalia-greeter passwordless-sync enable $username"
  fi

  ui_ok "Desktop: greetd + Noctalia-Greeter (de, ohne Uhr)"
}

# Gaming-Stack: Basis aus packages.list, Nischen-Tools aus chaotic.
extras_gaming() {
  ui_step "Gaming"
  arch-chroot "$TARGET" pacman -S --needed --noconfirm \
    heroic-games-launcher-bin protonplus lsfg-vk-git \
    || die "Gaming-Pakete (chaotic) nicht installierbar"

  # NixOS-Lion nutzte BedrockOnLinux (Windows-Client, echte Xbox-Friends/
  # Einladungen). mcpelauncher waere die Android-Runtime, kann aber keine
  # Xbox-Live-Einladungen empfangen -> bewusst nicht verwenden.
  if [ "${BEDROCK:-0}" = 1 ]; then
    extras_bedrock
  fi

  if [ "${FAUGUS:-0}" = 1 ]; then
    arch-chroot "$TARGET" pacman -S --needed --noconfirm faugus-launcher \
      || ui_warn "faugus-launcher nicht verfuegbar"
  fi

  # gamescope braucht CAP_SYS_NICE (NixOS: programs.gamescope.capSysNice).
  arch-chroot "$TARGET" setcap cap_sys_nice=ep /usr/bin/gamescope 2>/dev/null \
    || ui_warn "gamescope: cap_sys_nice nicht gesetzt"

  ui_ok "Heroic, ProtonPlus, lsfg-vk (ggf. Bedrock/Faugus) installiert"
}

# BedrockOnLinux: Windows-Bedrock (GDK) via Wine, mit echten Xbox-Friends/
# Einladungen/Realms. Offizielles AppImage (kein Arch-Paket), SHA256-gepinnt.
# v2.3.1, SHA256 aus BedrockOnLinux-2.3.1-SHA256SUMS (offizielles Release).
# Das AppImage aktualisiert sich nach der Installation selbst.
extras_bedrock() {
  ui_step "Minecraft Bedrock (BedrockOnLinux)"

  local ver="2.3.1"
  local sha="15a4a978b711f268f34c5761c68b93e852701c133586a8f188748b6e8972fedb"
  local url="https://github.com/Wyze3306/BedrockOnLinux/releases/download/v${ver}/BedrockOnLinux-${ver}-x86_64.AppImage"
  local username="${USERNAME:-mortiferus}"
  local uid gid
  uid="$(arch-chroot "$TARGET" id -u "$username")"
  gid="$(arch-chroot "$TARGET" id -g "$username")"

  install -d -m 1777 "$TARGET/var/tmp"
  local tmp="$TARGET/var/tmp/BedrockOnLinux-${ver}.AppImage"

  if ! curl -fL --retry 3 --retry-delay 2 --connect-timeout 15 --max-time 900 \
       -o "$tmp" "$url"; then
    ui_warn "BedrockOnLinux-Download fehlgeschlagen – manuell: $url"
    rm -f "$tmp"
    return 0
  fi
  if ! printf '%s  %s\n' "$sha" "$tmp" | sha256sum -c - >/dev/null 2>&1; then
    ui_warn "BedrockOnLinux: SHA256 falsch – Download verworfen"
    rm -f "$tmp"
    return 0
  fi

  install -d -o "$uid" -g "$gid" -m 755 "$TARGET/home/$username/Applications"
  install -o "$uid" -g "$gid" -m 755 "$tmp" \
    "$TARGET/home/$username/Applications/BedrockOnLinux.AppImage"
  rm -f "$tmp"

  local desktop_dir="$TARGET/home/$username/.local/share/applications"
  install -d -o "$uid" -g "$gid" -m 755 "$desktop_dir"
  cat > "$desktop_dir/bedrock-on-linux.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=Minecraft Bedrock
GenericName=BedrockOnLinux
Comment=Minecraft Bedrock (Windows GDK) mit Xbox-Friends/Einladungen
Exec=/home/$username/Applications/BedrockOnLinux.AppImage gui
Icon=applications-games
Terminal=false
Categories=Game;ActionGame;
Keywords=minecraft;bedrock;
StartupNotify=true
StartupWMClass=BedrockOnLinux
EOF
  chown "$uid:$gid" "$desktop_dir/bedrock-on-linux.desktop"

  ui_ok "BedrockOnLinux $ver installiert (Xbox-Friends/Einladungen)"
}

# Sunshine (Game-Streaming-Host, nex-only) aus dem offiziellen LizardByte-Repo.
# Nicht aus der AUR: das Bin-Paket dort ist gegen feste Bibliotheksversionen
# gebaut (libicu) und bricht bei Systemupdates. LizardByte baut taeglich neu.
# autoStart bleibt aus (wie services.sunshine.autoStart = false in NixOS);
# das Paket setzt cap_sys_admin/cap_sys_nice selbst (Pendant zu capSysAdmin).
extras_sunshine() {
  ui_step "Sunshine (Game-Streaming)"
  if ! grep -q '^\[lizardbyte\]' "$TARGET/etc/pacman.conf"; then
    printf '\n[lizardbyte]\nSigLevel = Optional\nServer = https://github.com/LizardByte/pacman-repo/releases/latest/download\n' \
      >> "$TARGET/etc/pacman.conf"
  fi
  arch-chroot "$TARGET" pacman -Sy --noconfirm >/dev/null
  arch-chroot "$TARGET" pacman -S --needed --noconfirm sunshine \
    || die "sunshine (lizardbyte) nicht installierbar"
  # uinput/uhid fuer virtuelles Gamepad (modprobe im chroot greift nicht)
  if ! grep -q '^uinput$' "$TARGET/etc/modules-load.d/nex.conf" 2>/dev/null; then
    printf 'uinput\nuhid\n' >> "$TARGET/etc/modules-load.d/nex.conf"
  fi
  ui_ok "Sunshine installiert (User-Service, nicht autostart)"
}

# Desktop-/Zusatz-Apps, die es nur in chaotic gibt.
extras_apps() {
  ui_step "Zusatz-Apps (chaotic)"
  arch-chroot "$TARGET" pacman -S --needed --noconfirm \
    bibata-cursor-theme tela-icon-theme vinegar python-pynput \
    vkbasalt lib32-vkbasalt arch-update \
    || ui_warn "einzelne chaotic-Apps nicht verfuegbar"

  if [ "${SCANNER:-1}" = 1 ]; then
    arch-chroot "$TARGET" pacman -S --needed --noconfirm naps2 \
      || ui_warn "naps2 nicht verfuegbar"
  fi

  if [ "${ORCA:-0}" = 1 ]; then
    arch-chroot "$TARGET" pacman -S --needed --noconfirm orca-slicer-bin \
      || ui_warn "orca-slicer-bin nicht verfuegbar"
  fi

  # xone: Xbox-Controller (USB-Dongle + BT) - DKMS baut im Chroot
  arch-chroot "$TARGET" pacman -S --needed --noconfirm \
    xone-dkms-git xone-dongle-firmware \
    || ui_warn "xone nicht installierbar (Xbox-Controller bleibt bei xpad)"
  ui_ok "Cursor/Icon-Theme, NAPS2, Vinegar, python-pynput, xone"
}

# Dienste wie im NixOS-Setup (Bluetooth, Drucken, DNS-Cache, Zeit, Firmware).
extras_services() {
  ui_step "Dienste"

  local unit
  for unit in bluetooth.service power-profiles-daemon.service upower.service \
              udisks2.service irqbalance.service colord.service smartd.service \
              cups.socket avahi-daemon.service avahi-daemon.socket \
              fwupd.service fwupd-refresh.timer acpid.service \
              cups-browsed.service logrotate.timer; do
    arch-chroot "$TARGET" systemctl enable "$unit" >/dev/null 2>&1 \
      || ui_warn "$unit nicht aktivierbar"
  done

  # Firewall (nftables) nur wenn der Host eine Regelsammlung mitbringt
  if [ -f "$TARGET/etc/nftables.conf" ]; then
    arch-chroot "$TARGET" systemctl enable nftables.service nftables-appslice.service >/dev/null 2>&1 \
      || ui_warn "nftables.service/nftables-appslice.service nicht aktivierbar"
  fi

  if [ "${LAPTOP:-1}" = 1 ]; then
    # Setzt die 60%-Grenze einmalig ueber UPower (ConditionPathExists: nur wenn
    # UPower noch keinen Zustand gespeichert hat). Danach ist Noctalia
    # (Energie-Panel) massgeblich - siehe legion-conservation-mode.
    arch-chroot "$TARGET" systemctl enable legion-conservation-mode.service >/dev/null 2>&1 \
      || ui_warn "legion-conservation-mode.service nicht aktivierbar"
  fi
  if [ -f "$TARGET/etc/systemd/system/legion-ai-mode-dkms.service" ]; then
    arch-chroot "$TARGET" systemctl enable legion-ai-mode-dkms.service >/dev/null 2>&1 \
      || ui_warn "legion-ai-mode-dkms.service nicht aktivierbar"
  fi
  if [ "${GPU:-nvidia}" = nvidia ]; then
    for unit in nvidia-suspend.service nvidia-resume.service nvidia-hibernate.service; do
      arch-chroot "$TARGET" systemctl enable "$unit" >/dev/null 2>&1 \
        || ui_warn "$unit nicht aktivierbar"
    done
  fi

  # WLAN ueber iwd (Backend in /etc/NetworkManager/conf.d/10-wifi.conf)
  arch-chroot "$TARGET" systemctl enable iwd.service >/dev/null 2>&1 \
    || ui_warn "iwd.service nicht aktivierbar"

  # DNS-Cache (systemd-resolved), resolv.conf zeigt auf den Stub
  if arch-chroot "$TARGET" systemctl enable systemd-resolved.service >/dev/null 2>&1; then
    ln -sf /run/systemd/resolve/stub-resolv.conf "$TARGET/etc/resolv.conf"
  else
    ui_warn "systemd-resolved nicht aktivierbar"
  fi

  # Zeit: chrony statt systemd-timesyncd
  arch-chroot "$TARGET" systemctl disable systemd-timesyncd.service >/dev/null 2>&1 || true
  arch-chroot "$TARGET" systemctl enable chronyd.service >/dev/null 2>&1 \
    || ui_warn "chronyd.service nicht aktivierbar"

  # Bluetooth nicht automatisch einschalten (wie powerOnBoot = false)
  if [ -f "$TARGET/etc/bluetooth/main.conf" ]; then
    sed -i 's/^#\?AutoEnable=.*/AutoEnable=false/' "$TARGET/etc/bluetooth/main.conf"
  fi

  # Bazaar-Default (auto-update=true) aus etc/dconf/db/local.d kompilieren.
  if [ -d "$TARGET/etc/dconf/db/local.d" ]; then
    arch-chroot "$TARGET" dconf update >/dev/null 2>&1 \
      || ui_warn "dconf update fehlgeschlagen (dconf-Profil/system-db:local)"
  fi

  ui_ok "Bluetooth, Printing, DNS-Cache, chrony, fwupd, irqbalance aktiv"
}

# Flatpak + Bazaar (nur Hosts mit FLATPAK=1, z. B. lion-pc)
extras_flatpak() {
  ui_step "Flatpak + Bazaar"
  arch-chroot "$TARGET" pacman -S --needed --noconfirm flatpak \
    || die "flatpak nicht installierbar"
  arch-chroot "$TARGET" pacman -S --needed --noconfirm bazaar-git \
    || ui_warn "bazaar-git (chaotic) nicht verfuegbar"

  # Im Chroot laeuft systemd-resolved nicht -> /etc/resolv.conf zeigt ins Leere.
  local restore=0
  if [ -L "$TARGET/etc/resolv.conf" ]; then
    rm -f "$TARGET/etc/resolv.conf"
    cp /etc/resolv.conf "$TARGET/etc/resolv.conf"
    restore=1
  fi
  # Mitgelieferte .flatpakrepo-Datei: funktioniert auch ohne DNS/Netz im
  # Chroot. Der Key-Refresh-Timer holt spaeter den aktuellen Schluessel.
  if [ -f "$TARGET/usr/share/flatpak/flathub.flatpakrepo" ]; then
    arch-chroot "$TARGET" flatpak remote-add --if-not-exists --system flathub \
      /usr/share/flatpak/flathub.flatpakrepo \
      || ui_warn "Flathub-Remote nicht registriert (spaeter manuell)"
  else
    arch-chroot "$TARGET" flatpak remote-add --if-not-exists --system flathub \
      https://dl.flathub.org/repo/flathub.flatpakrepo \
      || ui_warn "Flathub-Remote nicht registriert (spaeter manuell)"
  fi
  if [ "$restore" = 1 ]; then
    rm -f "$TARGET/etc/resolv.conf"
    ln -sf /run/systemd/resolve/stub-resolv.conf "$TARGET/etc/resolv.conf"
  fi

  arch-chroot "$TARGET" systemctl enable flatpak-key-refresh.timer >/dev/null 2>&1 \
    || ui_warn "flatpak-key-refresh.timer nicht aktivierbar"

  # Bazaar-Daemon (Hintergrund-Auto-Update) beim Login starten. Die Unit hat
  # keinen [Install]-Abschnitt, `systemctl enable` scheitert deshalb; der
  # Symlink in graphical-session.target.wants ist der Weg (wie auf benny/lion).
  # Der Drop-in gegen den falschen BusName liegt in shared/config.
  if arch-chroot "$TARGET" test -f /usr/lib/systemd/user/io.github.kolunmi.Bazaar.service; then
    local username="${USERNAME:-mortiferus}" udir uid gid
    udir="$TARGET/home/$username/.config/systemd/user/graphical-session.target.wants"
    uid="$(stat -c %u "$TARGET/home/$username")"
    gid="$(stat -c %g "$TARGET/home/$username")"
    install -d -m 755 -o "$uid" -g "$gid" "$udir" \
      && ln -sfn /usr/lib/systemd/user/io.github.kolunmi.Bazaar.service "$udir/" \
      && chown -h "$uid:$gid" "$udir/io.github.kolunmi.Bazaar.service" \
      || ui_warn "Bazaar-Autostart nicht verlinkbar"
  fi

  ui_ok "Flatpak + Flathub, Bazaar (Auto-Update), Key-Refresh"
}

# gnome-keyring wie auf NixOS: PAM entriegelt den Schluesselbund beim Login,
# Portal-Zuordnung (Secret -> gnome-keyring) liegt in hosts/<host>/config.
extras_keyring() {
  ui_step "Schluesselbund (gnome-keyring)"
  local pam f
  for pam in login greetd; do
    f="$TARGET/etc/pam.d/$pam"
    [ -f "$f" ] || continue

    # WICHTIG: Die auth-Zeile muss HINTER dem auth-include stehen. Erst dort
    # hat pam_unix PAM_AUTHTOK gesetzt; davor meldet gkr-pam "no password is
    # available for user" und der Bund bleibt zu.
    # Bewusst kein "schon vorhanden"-Guard: eine falsch platzierte Zeile aus
    # einer alten Installation wird so bei jedem Lauf korrigiert.
    awk '
      /^auth[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so([[:space:]]|$)/ { next }
      { line[++n] = $0 }
      END {
        last = 0
        for (i = 1; i <= n; i++)
          if (line[i] ~ /^auth[[:space:]]/) last = i
        for (i = 1; i <= n; i++) {
          print line[i]
          if (i == last) print "auth       optional     pam_gnome_keyring.so"
        }
      }' "$f" > "$f.tmp" && mv "$f.tmp" "$f"

    # session-Zeile genau einmal, ans Ende (startet den Daemon und entriegelt)
    grep -qE '^session[[:space:]]+optional[[:space:]]+pam_gnome_keyring\.so' "$f" \
      || printf 'session    optional     pam_gnome_keyring.so auto_start\n' >> "$f"
  done
  ui_ok "PAM: Keyring entriegelt automatisch beim Login"
}

# System-Tuning: accounts-daemon (Greeter-Userliste), ananicy-cpp.
extras_system() {
  ui_step "System-Tuning"

  arch-chroot "$TARGET" systemctl enable accounts-daemon.service

  # paru (AUR-Helper) aus chaotic; base-devel kommt aus packages.list.
  arch-chroot "$TARGET" pacman -S --needed --noconfirm paru \
    || ui_warn "paru nicht installierbar – AUR-Pakete manuell bauen"
  # Unsere /etc/paru.conf bleibt; das Paket legt sonst eine .pacnew daneben.
  rm -f "$TARGET/etc/paru.conf.pacnew"

  arch-chroot "$TARGET" pacman -S --needed --noconfirm ananicy-rules-git \
    || ui_warn "ananicy-rules-git nicht verfuegbar – nur ananicy-cpp"
  install -d -m 755 "$TARGET/etc/ananicy.d"
  cat > "$TARGET/etc/ananicy.d/00-defaults.conf" <<'EOF'
check_freq = 15
loglevel = "warn"
log_applied_rule = false
cgroup_realtime_workaround = false
apply_cgroup = false
EOF
  arch-chroot "$TARGET" systemctl enable ananicy-cpp.service \
    || die "ananicy-cpp.service fehlt (Paket ananicy-cpp installiert?)"

  # scx_loader nur auf Hosts, die scx-tools installiert haben (nex: ja,
  # lion: nein - der Desktop nutzt nur ananicy). Der Loader steckt in
  # scx-tools, nicht in scx-scheds.
  if arch-chroot "$TARGET" pacman -Qq scx-tools >/dev/null 2>&1; then
    arch-chroot "$TARGET" systemctl enable scx_loader.service \
      || die "scx_loader.service fehlt (Paket scx-tools installiert?)"
  fi

  # bpftune (NixOS: services.bpftune.enable) – nur chaotic, daher erst hier.
  arch-chroot "$TARGET" pacman -S --needed --noconfirm bpftune-git \
    || ui_warn "bpftune-git nicht verfuegbar – ohne Netzwerk-Auto-Tuning"
  arch-chroot "$TARGET" systemctl enable bpftune.service \
    || ui_warn "bpftune.service fehlt"

  # MS-Corefonts (nur chaotic)
  arch-chroot "$TARGET" pacman -S --needed --noconfirm ttf-ms-fonts \
    || ui_warn "ttf-ms-fonts nicht verfuegbar"

  ui_ok "accounts-daemon, ananicy-cpp, scx_loader, bpftune aktiv"
}
