# Arch-Fix – verifizierte Fehlerbilder auf `nex`

Stand: 2026-11-24. Bezug: Port von NixOS nach Arch (`docs/STATUS.md`).
Hier stehen nur Dinge, die auf dem **laufenden** System reproduziert und
behoben wurden – jeweils mit Ursache, Sofort-Fix und dem Fix für den
Installer. Ziel: Eine Neuinstallation liefert diese Fehler nicht mehr.

Betroffen: `nex` (Legion 5, Ryzen 5 5600H + RTX 3070 Mobile), Umbriel +
Noctalia + noctalia-greeter (greetd).

> **Stand der Umsetzung:** Die Fixes aus § 1, § 2 und § 5 sowie der
> PAM-Fix aus § 3 sind im Installer eingebaut
> (`hosts/{nex,lion-pc}/home/.config/umbriel/config.toml`, `install.sh`,
> `lib/base.sh`, `lib/extras.sh`). Noch **nicht** durch einen kompletten
> ISO-Installationslauf validiert – bisher nur `bash -n`, isolierte Tests
> der `awk`-/`find`-Snippets und Abgleich mit dem laufenden System.

---

## 1. Noctalia startet nach dem Login nicht

### Symptom
Nach dem Login läuft Umbriel, aber es gibt keine Bar, kein Wallpaper, keine
Shell. `pgrep noctalia` ist leer. Auf tty1 läuft die Wayland-Session, auf
tty2 nur die Textkonsole – das ist **nicht** die Ursache, sondern nur der
Grund, warum es zuerst so aussah.

### Ursache
`~/.config/umbriel/config.toml` hatte:

```toml
[general]
autostart = []

[include.optional]
files = ["../autostart.nix"]   # NixOS-Relikt
```

Auf NixOS kamen die Autostarts aus `autostart.nix` (systemd-User-Units). Auf
Arch existiert diese Datei und die Units nicht. Umbriel startet also nichts.

### Fix
```toml
[general]
autostart = ["noctalia"]
```

Das NixOS-Include ist entfernt, der Kommentar in der Datei erklärt jetzt,
dass Umbriel die Shell selbst startet.

**Wichtig:** Noctalia darf **nicht zusätzlich** über
`~/.config/autostart/*.desktop` oder eine systemd-User-Unit starten – sonst
laufen zwei Instanzen (doppelte Bar, doppelte IPC-Antworten).

### Installer
- `hosts/*/home/.config/umbriel/config.toml` muss
  `autostart = ["noctalia"]` enthalten.
- Kein `autostart.nix`-Include, keine Noctalia-Unit, kein XDG-Autostart.
- Prüfen: `pgrep -a noctalia` und `ps -o pid,ppid,comm -C noctalia`
  (PPID muss Umbriel sein).

---

## 2. Greeter-Sync: „refusing untrusted greeter sync helper“

### Symptom
`noctalia msg greeter-sync` scheitert, im Journal steht:

```
refusing untrusted greeter sync helper
```

Der Greeter behält Wallpaper/Palette/Font der Standard-Installation.

### Ursache (zwei Blocker)

1. **`/usr` war `775 root:root`** (gruppen-schreibbar). Der Greeter-Sync
   prüft alle Elternverzeichnisse des Helpers; ein gruppen- oder
   welt-schreibbarer Pfad gilt als unsicher → Helper wird abgelehnt.
   Betroffen waren `/usr`, `/usr/local`, `/usr/local/bin`.
2. **`/etc/polkit-1` war `775 root:root`**. Dadurch wurden die
   Polkit-Regeln nicht zuverlässig geladen und `pkexec` konnte den Aufruf
   nicht autorisieren.

Beides kam vom Installer, siehe § 5 (Ursache: `cp -a` der Config-Overlays).

### Fix (Sofort)
```bash
sudo chmod 755 /usr /usr/local /usr/local/bin
sudo chmod 755 /etc/polkit-1
```

Passwortlosen Sync für den Benutzer aktivieren:
```bash
sudo noctalia-greeter passwordless-sync enable mortiferus
# -> Enabled passwordless appearance sync for 'mortiferus'.
```

Ergebnis: `/etc/polkit-1/rules.d/49-noctalia-greeter-passwordless-sync.rules`
(Verzeichnis ist `750 root:polkitd`, deshalb braucht `status`/`ls` dort
`sudo`).

### Wichtig: Neustart von Noctalia nötig
Der IPC-Handler `greeter-sync` wird **nur beim Start** von Noctalia
registriert. Vor dem Fix lief der Helper noch als „untrusted“, deshalb
antwortete der laufende Prozess weiter mit `error: unknown command`.
Nach einmal Aus-/Einloggen (oder Reboot) ist der Handler da.

### Settings (bleiben so)
`~/.local/state/noctalia/settings.toml`:

```toml
[shell]
polkit_agent = true

[shell.greeter_sync]
auto_sync = true
privilege_command = "pkexec"
```

`auto_sync = true` überträgt Änderungen an Wallpaper, Palette, Theme-Modus
und Shell-Font (kurz debounced) automatisch. Für eine reine
Corner-Radius-Änderung reicht das nicht – dann einmal
`noctalia msg greeter-sync`.

### Verifikation
```bash
noctalia msg greeter-sync                    # -> ok
journalctl --user -b | grep -i 'greeter-sync'
```
Erwartete Zeilen (gekürzt):
```
[greeter-sync] greeter sync: staging output_transforms "eDP-1:normal"
[greeter-sync] greeter sync: staging output_scales "eDP-1:1.000"
[greeter-sync] greeter sync: staged wallpaper for 'eDP-1' -> wallpaper-eDP-1.png
[greeter-sync] synced shell appearance to greeter
```
```bash
sudo ls -l /var/lib/noctalia-greeter/        # sync.toml + wallpaper-eDP-*.png
sudo cat /var/lib/noctalia-greeter/sync.toml
sudo noctalia-greeter passwordless-sync status mortiferus
```
Dann ausloggen: Der Greeter liest `sync.toml` beim Start und zeigt das
Design.

### Installer (eingebaut)
- `/var/lib/noctalia-greeter` als `750 greeter:greeter` anlegen und
  `greeter.toml` (644, `greeter:greeter`) hineinlegen – war schon so.
- Rechte-Normalisierung nach dem Overlay-Kopieren in `lib/base.sh`
  (siehe § 5) → `/usr` ist beim Sync vertrauenswürdig.
- `extras_desktop` ruft im Chroot jetzt
  `noctalia-greeter passwordless-sync enable "$username"` auf – nach der
  Rechte-Normalisierung, vor dem ersten Login. Schlägt es fehl, gibt es
  nur eine Warnung mit dem Nachhol-Befehl (kein Abbruch der Installation).
- **Offen:** Prüfen, ob
  `hosts/nex/config/etc/polkit-1/rules.d/50-noctalia-sync.rules` noch
  gebraucht wird. Die Regel adressiert die alte Action
  `org.noctalia.greeter.sync-appearance`; die aktuelle
  `noctalia-greeter`-Version legt ihre Regel selbst über
  `passwordless-sync enable` ab. Doppelte Regeln schaden nicht, die alte
  Action-ID greift aber evtl. nicht mehr.

---

## 3. GNOME-Keyring wird beim Login nicht entsperrt

### Symptom
Nach dem Login erscheint ein Dialog „Der Schlüsselbund … wurde nicht
entsperrt“ (gcr-prompter). Im Journal:

```
gkr-pam: no password is available for user
gnome-keyring-daemon: couldn't unlock the login keyring
```

Unter NixOS trat das nicht auf, weil das PAM-Modul die Zeile korrekt
einsortiert hat.

### Ursache
`lib/extras.sh` (`extras_keyring`, ca. Zeile 445) fügt die auth-Zeile so ein:

```sh
sed -i '1a auth       optional     pam_gnome_keyring.so' "$f"
```

Das landet direkt nach `#%PAM-1.0`, also **vor** `auth include
system-local-login`. Zu diesem Zeitpunkt hat `pam_unix` das Passwort noch
nicht geprüft und `PAM_AUTHTOK` ist leer → `gkr-pam` meldet „no password is
available“ und der Bund bleibt zu.

Aktueller (falscher) Stand auf `nex`:

```
1  #%PAM-1.0
2  auth       optional     pam_gnome_keyring.so     <- zu früh
4  auth       requisite    pam_nologin.so
5  auth       include      system-local-login
...
9  session    optional     pam_gnome_keyring.so auto_start   <- korrekt
```

`/etc/pam.d/greetd` und `/etc/pam.d/login` sind beide betroffen. Die
Paket-Defaults (`greetd`, `util-linux`) enthalten **keine**
Keyring-Zeilen – der Installer muss sie also selbst und an der richtigen
Stelle setzen.

### Korrekte Reihenfolge
Die auth-Zeile gehört **hinter** den letzten `auth`-Eintrag (bzw. hinter
`auth include system-local-login`), die session-Zeile ans Ende:

```
#%PAM-1.0

auth       required     pam_securetty.so
auth       requisite    pam_nologin.so
auth       include      system-local-login
auth       optional     pam_gnome_keyring.so

account    include      system-local-login
session    include      system-local-login
session    optional     pam_gnome_keyring.so auto_start
```

`use_authtok` ist nicht nötig und für Fingerprint-Logins sogar schädlich
(dort gibt es kein Passwort, der Login soll trotzdem funktionieren).

### Fix (Sofort)
Fertiges Skript liegt unter `/tmp/opencode/pam-keyring-fix.sh`:

```bash
sudo bash /tmp/opencode/pam-keyring-fix.sh
grep -n pam_gnome_keyring /etc/pam.d/greetd /etc/pam.d/login
```

Es legt Backups (`*.bak-<datum>`) an, entfernt eine evtl. vorhandene
falsche auth-Zeile und setzt sie hinter den letzten `auth`-Eintrag. Danach
einmal neu einloggen.

### Installer (eingebaut in `lib/extras.sh`, `extras_keyring`)

Der Code unten ist 1:1 der eingebaute Stand. Wichtig: kein
„schon vorhanden“-Guard mehr – eine falsch platzierte Zeile aus einer alten
Installation wird sonst nie repariert. Die Session-Zeile wird nur ergänzt,
wenn sie fehlt.

```sh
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
```

Auf `nex` wurde derselbe Stand mit `/tmp/opencode/pam-keyring-fix.sh`
angewendet; das Skript legt Backups (`*.bak-<datum>`) an.

### Verifikation
```bash
grep -n pam_gnome_keyring /etc/pam.d/greetd /etc/pam.d/login
journalctl -b | grep -i gkr-pam     # darf NICHT "no password is available" zeigen
```
Nach dem Re-Login: kein Keyring-Dialog mehr. Falls doch, hat der Bund ein
**anderes Passwort** als das Login-Passwort (z. B. weil er beim ersten
Prompt mit leerem/abweichendem Passwort angelegt wurde) → in Seahorse
(„Passwörter und Schlüssel“ → Standard-Schlüsselbund → Passwort ändern) auf
das Login-Passwort setzen.

Hinweis: Bei Login per Fingerprint gibt es grundsätzlich kein Passwort für
`gkr-pam`; dann bleibt nur ein separater Mechanismus (TPM/`pam_gaze`) oder
der Keyring bleibt zu. Für Passwort-Login über greetd ist die Reihenfolge
oben die vollständige Lösung.

---

## 4. Weitere Auffälligkeiten (keine Blocker)

### 4.1 Gruppen-schreibbare Verzeichnisse unter `/etc`
Nach der Installation waren 26 Root-Verzeichnisse `775 root:root`, u. a.
`/etc/systemd`, `/etc/systemd/system`, `/etc/udev`, `/etc/NetworkManager`,
`/etc/pipewire`, `/etc/wireplumber`, `/etc/xdg`, `/etc/modprobe.d`,
`/etc/sysctl.d`, `/etc/tmpfiles.d`, `/etc/fastfetch`, `/etc/firefox`.

Ursache und Fix: § 5. Auf `nex` bereits bereinigt (bis auf die 26
`/etc`-Verzeichnisse, die man mit einem Einzeiler nachziehen kann):

```bash
sudo find /etc -xdev -type d -perm -0020 -user root -group root -exec chmod g-w {} +
```

### 4.2 `display.toml`: GPU-/Konnektor-Kommentar vertauscht
Der Kommentar in `hosts/nex/home/.config/umbriel/cfg/display.toml` sagt:
PRIME-Hybrid (AMD iGPU) → `eDP-2`, dGPU-only → `eDP-1`. Auf `nex` ist es
umgekehrt: `eDP-1` ist das Panel (AU Optronics, AMD iGPU), `eDP-2` gehört
zur NVIDIA-dGPU und ist im Hybrid-Betrieb disconnected. Beide
`[output]`-Blöcke sind inhaltlich identisch, daher ist es nur ein
Doku-Fehler – aber ein irreführender. Bitte beim nächsten Edit korrigieren.

### 4.3 `systemctl --user restart umbriel.service` startet den nested Backend
Die User-Manager-Umgebung kann `WAYLAND_DISPLAY=wayland-0` enthalten. Ein
Restart von `umbriel.service` erbt das und Umbriel versucht dann den
nested Wayland-Backend statt DRM. `start-umbriel` räumt die Variablen beim
Login-Rentry auf, ein manueller Restart tut das nicht.

Optionale Härtung (Drop-in):
```ini
# /etc/systemd/user/umbriel.service.d/10-unset-wayland.conf
[Service]
UnsetEnvironment=WAYLAND_DISPLAY WAYLAND_SOCKET DISPLAY
```

### 4.4 `noctalia-greeter passwordless-sync status` braucht `sudo`
Auf `nex` ist `/etc/polkit-1/rules.d` `750 root:polkitd` – das ist der
Paket-Default. Als normaler Benutzer scheitert das Lesen, mit `sudo`
funktioniert es. Nach einer frischen Installation mit normalisierten
Rechten ist der Ordner `755 root:root`; dann geht `status` auch ohne
`sudo` (siehe § 5, „Bewusste Abweichung“).

### 4.5 `sudoers.d`: der letzte Treffer gewinnt
`/etc/sudoers.d/wheel` enthält `%wheel ALL=(ALL:ALL) ALL` (Passwortpflicht).
Eine NOPASSWD-Regel in `10-…` oder `99-…` wird **davor** gelesen und damit
überschrieben – Ziffern sortieren vor Buchstaben, `wheel` kommt zuletzt.
Deshalb heißt die nex-Regel `zzz-mortiferus-nopasswd`. Weitere Fallstricke:

- Modus `0440 root:root` – sudo ignoriert falsch berechtigte Dateien.
- Dateinamen ohne `.` – sudo überspringt in `sudoers.d` Dateien, die auf
  `~` enden oder einen Punkt enthalten (Editor-/Paket-Backups).
- Prüfen mit `sudo visudo -c` (parst auch die Drop-ins, aber **nicht** die
  Reihenfolge) und `sudo -k; sudo -n true`.

Im Installer: `NOPASSWD_SUDO=1` in `hosts/nex/settings.env` und
`hosts/benny/settings.env` (lion: `0`), erzeugt in `lib/base.sh` direkt nach
der `wheel`-Datei.

---

## 5. Installer-Fix: Rechte nach dem Overlay-Kopieren normalisieren

### Ursache
`lib/base.sh` kopiert die Config-Overlays mit `cp -a`:

```sh
cp -a "${REPO_DIR:-.}/shared/config/." "$TARGET/"
cp -a "$profile/config/." "$TARGET/"
```

`cp -a` erhält Verzeichnis-Modi. Git speichert keine Verzeichnis-Modi; der
Checkout (bzw. der ISO-Build) lief mit `umask 002`, also entstanden die
Verzeichnisse im Repo als `775`. Beim Mergen auf das Zielsystem werden
diese Modi auf die **bestehenden** Verzeichnisse wie `/usr`, `/etc/systemd`
usw. angewendet – daher `775 root:root` und die abgelehnten Helper.

Dass genau die Verzeichnisse betroffen sind, die es im Overlay gibt
(`shared/config/usr`, `shared/config/etc/...`), bestätigt die Ursache.

### Fix (eingebaut)
1. `install.sh`, direkt nach `set -Eeuo pipefail`:
   ```sh
   umask 022
   ```
2. `lib/base.sh`, nach beiden Overlay-`cp -a`-Aufrufen:
   ```sh
   if [ -d "$TARGET/etc" ]; then
     find "$TARGET/etc" "$TARGET/usr" -xdev \
       \( -type d -o -type f \) -perm /022 -user root -group root \
       -exec chmod go-w {} + 2>/dev/null || true
   fi
   ```
   (`-perm /022` = Gruppen- **oder** Andere-Schreibrecht gesetzt;
   `chmod go-w` entfernt nur das Schreibrecht, `r-x` und Exec-Bits
   bleiben. Gilt bewusst auch für Dateien: ein gruppen-schreibbares
   Skript in `/usr/local/bin` wäre derselbe Vertrauensbruch.)

**Warum nicht `cp -a --no-preserve=mode`?** Getestet: cp legt neue Dateien
dann mit `0666 & ~umask` an, also `644` – das Exec-Bit der Skripte in
`usr/local/bin` geht verloren. Die Normalisierung nach `cp -a` ist
deshalb der richtige Weg.

**Bewusste Abweichung:** `/etc/polkit-1/rules.d` ist im Paket
`750 root:polkitd`, nach der Normalisierung `755 root:root`. Funktional
unkritisch (polkitd liest die Regeln weiterhin, der Ordner ist nicht
schreibbar) – nur `noctalia-greeter passwordless-sync status` braucht dann
kein `sudo` mehr.

### Prüfen (nach Installation)
```bash
find /usr /usr/local /etc -xdev -type d -perm -0020 -user root -group root
# muss leer sein (bzw. nur bewusst gruppen-schreibbare Pfade zeigen)
stat -c '%a %U:%G %n' /usr /usr/local /usr/local/bin /etc/polkit-1
```

---

## 6. Checkliste nach einer Neuinstallation

```bash
# 1) Shell-Autostart
pgrep -a noctalia
noctalia msg status
ps -o pid,ppid,comm -C noctalia          # PPID = umbriel

# 2) Rechte (Voraussetzung fuer Greeter-Sync/pkexec)
stat -c '%a %U:%G %n' /usr /usr/local /usr/local/bin /etc/polkit-1
sudo find /etc -xdev -type d -perm -0020 -user root -group root

# 3) Greeter-Sync
noctalia msg greeter-sync                       # -> ok
journalctl --user -b | grep -i greeter-sync
sudo ls -l /var/lib/noctalia-greeter/
sudo cat /var/lib/noctalia-greeter/sync.toml
sudo noctalia-greeter passwordless-sync status <user>

# 4) Keyring
grep -n pam_gnome_keyring /etc/pam.d/greetd /etc/pam.d/login
journalctl -b | grep -i gkr-pam                 # kein "no password is available"

# 5) Optik
#    ausloggen -> Greeter muss Wallpaper/Palette/Font/Layout zeigen
```

Wenn 2–4 passen, ist der Rest (Wallpaper, Palette, Font, Layout im Greeter)
automatisch korrekt – `auto_sync = true` übernimmt das beim Login und bei
Änderungen.

---

## 7. Umgesetzte Änderungen (2026-11-24)

| Datei | Änderung |
|---|---|
| `hosts/nex/home/.config/umbriel/config.toml` | `autostart = ["noctalia"]`, NixOS-Kommentar ersetzt |
| `hosts/lion-pc/home/.config/umbriel/config.toml` | dito |
| `install.sh` | `umask 022` nach `set -Eeuo pipefail` |
| `lib/base.sh` | Rechte-Normalisierung (`go-w`) nach den Overlay-`cp -a`-Aufrufen; `NOPASSWD_SUDO=1` erzeugt `zzz-<user>-nopasswd` |
| `hosts/nex/settings.env` | `NOPASSWD_SUDO=1` (sudo ohne Passwort) |
| `hosts/benny/settings.env` | `NOPASSWD_SUDO=1` (sudo ohne Passwort, Remotearbeit) |
| `hosts/lion-pc/settings.env` | `NOPASSWD_SUDO=0` (lion behält die Abfrage) |
| `lib/extras.sh` (`extras_keyring`) | PAM-Reihenfolge via `awk`, „schon vorhanden“-Guard entfernt |
| `lib/extras.sh` (`extras_desktop`) | `noctalia-greeter passwordless-sync enable "$username"` im Chroot |
| `docs/STATUS.md` | Verweis auf diese Datei |

Noch offen: kompletter Testlauf über die ISO (`./scripts/build-iso.sh` +
`test/test-installer.sh`), danach die Checkliste aus § 6 auf dem
installierten System. Die laufende Maschine `nex` wurde zusätzlich manuell
gefixt (Rechte, PAM, passwordless-sync) – dokumentiert in § 1–3. Die
zweite Runde (Audio, udev, Greeter-Home, WLAN-Regdomain) steht in § 8.

---

## 8. Weitere Portierungsfehler (2026-11-24)

Beim ersten vollständigen Systemcheck nach dem Login gefunden, live auf
`nex` behoben und ins Installer-Overlay übernommen.

### 8.1 WirePlumber: zusammengesetzte Schlüssel sind kein SPA-JSON
Die aus NixOS übernommene `90-gc7.conf` enthielt
`actions."update-props"."priorities" = [...]`. SPA-JSON verkettet keine
gequoteten Schlüsselteile mit Punkten; WirePlumber verwirft die ganze
Datei:

```
wp-conf: failed to open '.../90-gc7.conf':
section 'device.profile.priority.rules' has no value
```

Folge: weder die Profil-Priorität noch `monitor.alsa.rules` wurden geladen;
die GC7 blieb auf `analog-stereo` (kein 7.1-Game-/Voice-Stream, kein
ChatMix). Richtig ist die dokumentierte Form:

```
actions = {
    update-props = {
        priorities = [ "pro-audio" ]
    }
}
```

Verifiziert: `pactl list cards` → `Active Profile: pro-audio`;
`wpctl status` listet `GC7 Game (7.1)` und `GC7 Voice (Chat)`.

### 8.2 `param_eq`: `config.filename` ist kein Node-Schlüssel
In PipeWire 1.6 gehört der Dateiname in die `config`-Sektion:

```
config = { filename = "/etc/pipewire/mmx330-filters.txt" }
```

Vorher: `spa.filter-graph: unexpected node key 'config.filename'` und
`param_eq: requires a config section`. Der virtuelle Sink erschien zwar,
blieb aber stumm. Nach dem Fix lädt der Graph beim ersten Ton ohne Fehler
(Test mit `pw-play`, `pw-top` zeigt 8 Kanäle @ 48 kHz).

### 8.3 udev `RUN`: `$$`-Escapes beim Port verloren
NixOS schreibt die Regel als `$$(cat ...)`: udev ersetzt `$$` durch ein
literales `$` und übergibt erst dann an `/bin/sh -c`. In der Arch-Datei
standen nur noch `$(...)`; udev deutet das als eigene Substitution:

```
Invalid value "..." for RUN (char 101: invalid substitution type)
```

Dadurch wurde `snd_hda_intel.power_save` nie geschaltet. Statt die Escapes
zu reparieren, liegt die Logik jetzt in
`/usr/local/bin/snd-hda-powersave` (`init|ac|battery`); die Regeln rufen
nur noch das Skript auf. Getestet: `battery` → 10, `ac` → 0.

### 8.4 Greeter ohne HOME
Das `greetd`-Paket legt `greeter` mit `HOME=/` an; der Keyring im
Greeter-Session scheiterte mit
`unable to create keyring dir: /.local/share/keyrings`. `extras_desktop`
setzt das Home jetzt auch bei bereits existierendem User per
`usermod -d /var/lib/noctalia-greeter`. Live nachgezogen; der Ordner ist
`750 greeter:greeter` und für den Keyring beschreibbar.

### 8.5 WLAN-Regdomain
`/etc/udev/rules.d/99-wifi-regdom.rules` (`iw reg set DE`) war
wirkungslos: `wireless-regdb` fehlte, und die Intel-Karte ist ein
self-managed wiphy (LAR). Jetzt: `wireless-regdb` in
`shared/packages.list`, `Country=DE` in `etc/iwd/main.conf`, die udev-Regel
entfällt. Die Karte zeigt bereits `country DE` (vom AP); die globale
Regdomain greift nach dem nächsten Reboot.

### 8.6 Anzeige-Kommentare
`cfg/display.toml` behauptete, im Hybridbetrieb fahre die iGPU `eDP-2`.
Tatsächlich ist `card1` (amdgpu) = `eDP-1` (verbunden) und `card0`
(nvidia) = `eDP-2` (getrennt). Nur Kommentare und Überschriften getauscht;
die beiden Output-Blöcke bleiben inhaltlich identisch.

### 8.7 Beim Abgleich mit `kernel-tuning.nix` nachgezogen

Zwei Punkte aus der NixOS-Vorlage fehlten noch:

- **bpftune** (`services.bpftune.enable`): `bpftune-git` kommt aus chaotic
  und wird deshalb erst in `extras_system` installiert (pacstrap kennt das
  Repo noch nicht). Live getestet: `bpftune works fully`.
- **`security.pam.loginLimits`**: `@audio - rtprio 99` in
  `etc/security/limits.d/99-audio.conf`. `pam_limits.so` ist in
  `system-auth`/`system-services` aktiv; das Limit greift ab dem nächsten
  Login.

### 8.8 Lion-Härtung (Bazaar/Flatpak/OBEX/mpv/Bedrock/Tray)

Beim Abgleich mit dem NixOS-Lion-Profil zusätzlich geschlossen:

- **Bazaar-Auto-Update**: `dconf`-Default `io/github/kolunmi/Bazaar
  auto-update=true` (Profil `user`, `system-db:local`), `dconf update` im
  Installer. Das Arch-Paket bringt die User-Unit
  `io.github.kolunmi.Bazaar.service` bereits mit, aber ohne `[Install]`;
  deshalb ein Symlink in `graphical-session.target.wants`.
- **Flathub**: mitgelieferte `flathub.flatpakrepo` (kein DNS/Netz im
  Chroot nötig) plus `flatpak-key-refresh.timer` für Schlüsselrotation.
- **OBEX**: `bluez-obex` + Drop-in (`--auto-accept`,
  `~/Downloads/Bluetooth`), gestartet über `graphical-session.target`.
- **`mpv`**: fehlte in der gemeinsamen Paketliste (NixOS-Lion hatte es).
- **Bedrock**: NixOS-Lion nutzte `BedrockOnLinux` (Windows-GDK-Client via
  Wine) mit echten Xbox-Friends und Einladungen. Auf Arch gibt es kein
  Paket, aber ein offizielles AppImage. `BEDROCK=1` (nur lion) lädt v2.3.1
  SHA256-geprüft nach `~/Applications/BedrockOnLinux.AppImage` und legt
  einen Desktop-Eintrag an. `mcpelauncher` wird bewusst **nicht** verwendet:
  dessen Doku bestätigt, dass es keine Xbox-Live-Einladungen empfangen kann
  und Friend-Joins unzuverlässig sind.
  Erststart lädt das Spiel über den eigenen Microsoft-Account; Friends,
  Einladungen, Server und Realms funktionieren wie unter Windows. Alte
  Welten liegen unter
  `~/.local/share/bedrock-on-linux/compatdata/pfx/drive_c/users/steamuser/AppData/Roaming/Minecraft Bedrock`
  und müssen vor einem Wipe gesichert werden.
- **arch-update-Tray**: eigener User-Service, der auf Noctalias
  SNI-Watcher wartet; `ShowTrayWhenRelevant` entfernt, damit das Icon
  dauerhaft sichtbar ist.

### 8.9 MIME-Defaults aus NixOS übernommen

`modules/home/apps/mimeapps.nix` gilt jetzt auch auf Arch, als
`shared/home/.config/mimeapps.list` (für nex und lion):

- PDF → `org.pwmt.zathura-pdf-mupdf.desktop` (Backend `zathura-pdf-mupdf`
  ist Pflicht, sonst startet Zathura leer). Der User-Override nutzt `%F`
  statt `%U`, damit Thunar Dateipfade statt `file://`-URIs übergibt.
- Bilder (PNG/BMP/JPEG/GIF/WebP/TIFF/SVG) → `org.gnome.Loupe.desktop`
- Video → `mpv.desktop`
- Audio → `io.bassi.Amberol.desktop`
- Text/Code → `nvim.desktop`
- Browser/HTTP → `firefox.desktop`
- Mail → `org.mozilla.Thunderbird.desktop` (Arch-ID; NixOS nutzte
  `thunderbird.desktop`)
- Ordner → `thunar.desktop`

`amberol` und `mpv` wurden dafür in die gemeinsame Paketliste aufgenommen.
Live geprüft: `xdg-mime query default` liefert für alle Beispiele die
richtigen Programme.

### 8.10 Leiser Umbriel-Login

Beim Login über den Noctalia-Greeter blitzten Umbriel-Startmeldungen kurz
auf dem VT auf. `/usr/local/bin/start-umbriel` (vor `/usr/bin` im
greetd-PATH) startet jetzt `/usr/bin/start-umbriel` mit
`>/dev/null 2>&1`; das Paket-Skript bleibt unangetastet. Zum Debuggen
direkt `/usr/bin/start-umbriel` aufrufen.

### 8.11 Nex-Nachaudit (2026-11-24)

Vollständiger Abgleich von `hosts/nex/configuration.nix` + importierten
Modulen gegen das laufende Arch-System. Nachgezogen:

- `faugus-launcher` (chaotic) via `FAUGUS=1`; `orca-slicer-bin` via `ORCA=1`.
- `systembus-notify` (Paket + User-Service, NixOS `services.systembus-notify`).
- Kitty-Config (`/etc/xdg/kitty/kitty.conf`), mpv-Config (nex),
  Discord-Autostart mit SNI-Wartezeit.
- AusweisApp-Ports 24727/tcp+udp auf `wlan0`/`eno1`.
- `gamescope` `cap_sys_nice` + Pacman-Hook (NixOS `capSysNice`).
- `fs.file-max=2097152`, `plocate` stündlich, rtkit `LogLevelMax=info`,
  `vulkan-extra-layers`.
- `EDITOR=nvim` in der nex-Session.

Bewusste Abweichungen: Arch nutzt `nvidia-open-dkms` (NixOS-Modul steht
auf `open = false`, auf Ampere gleichwertig und live stabil); Nix-spezifische
Skripte (`nix-check`, `nvidia-track`, `boosteroid-track`, `audio-rate`,
`mic-check`) bleiben absichtlich draußen. Die NixOS-Gruppen
`networkmanager`/`greeter` entfallen (Arch: Polkit bzw. ACL).

### 8.12 Geänderte Dateien

| Datei | Änderung |
|---|---|
| `hosts/nex/config/etc/pipewire/pipewire.conf.d/99-gc7-eq.conf` | `config = { filename = ... }` |
| `hosts/nex/config/etc/wireplumber/wireplumber.conf.d/90-gc7.conf` | gültiges SPA-JSON (`actions = { update-props = { ... } }`) |
| `shared/config/etc/udev/rules.d/60-tuning.rules` | `RUN` ruft `snd-hda-powersave` statt Shell-Einzeiler |
| `shared/config/usr/local/bin/snd-hda-powersave` | neu: power_save-Umschaltung AC/Akku |
| `shared/config/etc/iwd/main.conf` | neu: `Country=DE` |
| `shared/config/etc/udev/rules.d/99-wifi-regdom.rules` | entfällt (wirkungslos) |
| `shared/packages.list` | `wireless-regdb` |
| `lib/extras.sh` (`extras_desktop`) | `usermod -d /var/lib/noctalia-greeter` für `greeter` |
| `lib/extras.sh` (`extras_system`) | `bpftune-git` + `bpftune.service` |
| `shared/config/etc/security/limits.d/99-audio.conf` | neu: `@audio - rtprio 99` |
| `shared/home/.config/systemd/user/arch-update-tray.service` | neu: Tray-Service (wartet auf SNI-Host) |
| `shared/home/.config/arch-update/arch-update.conf` | Tray immer sichtbar |
| `shared/config/etc/dconf/profile/user`, `.../db/local.d/00-bazaar` | Bazaar `auto-update=true` |
| `shared/config/usr/share/flatpak/flathub.flatpakrepo` | Flathub-Repo offline verfügbar |
| `shared/config/usr/local/bin/flatpak-key-refresh` | GPG-Key-Refresh |
| `shared/config/etc/systemd/system/flatpak-key-refresh.{service,timer}` | täglicher Key-Refresh |
| `lib/extras.sh` (`extras_flatpak`) | lokale `.flatpakrepo`, `dconf update`, Key-Timer |
| `lib/extras.sh` (`extras_gaming`) | `BedrockOnLinux`-AppImage (v2.3.1, SHA256) für `BEDROCK=1` |
| `hosts/lion-pc/settings.env` | `BEDROCK=1` |
| `hosts/lion-pc/home/.../settings.toml.baseline` | `nix-monitor` und Discord-Nix-Pfad entfernt |
| `hosts/lion-pc/home/.../graphical-session.target.wants/io.github.kolunmi.Bazaar.service` | Bazaar-Daemon beim Login |
| `shared/home/.config/systemd/user/obex.service.d/10-auto-accept.conf` | OBEX Auto-Accept |
| `shared/packages.list` | `mpv`, `amberol`, `bluez-obex`, `zathura-pdf-mupdf` |
| `shared/home/.config/mimeapps.list` | NixOS-MIME-Defaults (zathura/Loupe/mpv/Amberol/nvim/Thunderbird) |
| `shared/home/.local/share/applications/org.pwmt.zathura-pdf-mupdf.desktop` | `%F`-Override für Thunar |
| `shared/config/usr/local/bin/start-umbriel` | leiser Login-Wrapper (stdout/stderr → `/dev/null`) |
| `lib/extras.sh` (`extras_gaming`/`extras_apps`) | Faugus/Orca über `FAUGUS`/`ORCA`, `gamescope`-Cap |
| `hosts/nex/settings.env`, `hosts/lion-pc/settings.env` | `FAUGUS`/`ORCA` |
| `hosts/nex/config/etc/nftables.conf` | AusweisApp 24727/tcp+udp |
| `hosts/nex/config/etc/environment` | `EDITOR=nvim` |
| `hosts/nex/home/.config/mpv/mpv.conf` | NixOS-mpv-Config |
| `hosts/nex/home/.config/systemd/user/discord.service` | Discord-Autostart |
| `shared/config/etc/xdg/kitty/kitty.conf` | Kitty-Config |
| `shared/config/etc/pacman.d/hooks/99-gamescope-cap.hook` | `cap_sys_nice` nach Updates |
| `shared/config/etc/systemd/system/plocate-updatedb.timer.d/50-hourly.conf` | `plocate` stündlich |
| `shared/config/etc/systemd/system/rtkit-daemon.service.d/50-loglevel.conf` | rtkit-LogLevel |
| `shared/config/etc/sysctl.d/99-tuning.conf` | `fs.file-max` |
| `shared/config/usr/local/bin/wait-for-tray` | SNI-Wartezeit für Discord |
| `shared/home/.config/systemd/user/systembus-notify.service` | Systembus-Benachrichtigungen |
| `shared/packages.list` | `systembus-notify`, `libcap`, `vulkan-extra-layers` |
| `hosts/nex/home/.config/umbriel/cfg/display.toml` | eDP-Zuordnung in den Kommentaren korrigiert |

## 9. QEMU-Test Lion (2026-11-24)

Das ISO wurde gebaut (956 MB) und `lion-pc` in QEMU mit OVMF/UEFI,
headless über die serielle Konsole installiert und gebootet.

Ergebnis:

- Installation vollständig, erster Boot „running“, **keine failed Units**
- SSH über Hostfwd/Port 2222 funktioniert
- `pacman -Dk`: keine Datenbankfehler
- `greetd` + Noctalia-Greeter laufen; grafischer Login wurde headless nicht
  durchgeklickt (User-Services sind enabled, ohne Login erwartungsgemäß inaktiv)
- `flatpak`/Flathub + `flatpak-key-refresh.timer`, `bazaar-git` inkl.
  eingehendem Bazaar-User-Service
- `scx_loader` lädt `scx_lavd`; `bpftune`/`ananicy-cpp` aktiv
- BedrockOnLinux-AppImage (167 MB), Zathura-PDF-Backend, Kitty-Config,
  MIME-Defaults vorhanden
- Firewall: SSH nur aus LAN, sonst wie für lion vorgesehen
- `noctalia-greeter passwordless-sync enable lion` wurde erfolgreich
  ausgeführt („Enabled passwordless appearance sync for 'lion'“)

Beim Test gefundene und behobene Installer-Reste:

- `/var/tmp` war im Ziel 755 → `lib/disk.sh` setzt jetzt 1777
- `paru` hinterließ `/etc/paru.conf.pacnew` → wird in `extras_system` entfernt
- GRUB-Theme referenzierte `DejaVu Sans Regular 16`, die Datei fehlte →
  `lib/boot.sh` erzeugt sie jetzt zusätzlich
- QEMU headless nutzt `-vga std`; `virtio-vga` crasht in dieser
  QEMU-Version ohne Display.

Der echte Lion-Test bleibt für DDC/CI, AMD-GPU, Bedrock-Einladungen und den
visuellen Greeter/Noctalia-Login nötig.

## UEFI: dbx-Update bei vollem NVRAM (nex, Legion 5 82JU)

`fwupdmgr update` scheitert am 2026-11-24 mit:

```
UEFI dbx kann derzeit nicht aktualisiert werden:
Not enough efivarfs space, requested 30,7 KB and got 10,7 KB
```

**Ursache:** Der Block kommt von fwupd selbst, nicht vom Kernel. In
`man fwupd.conf` steht `IgnoreEfivarsFreeSpace` (Default `false`); fwupd
prüft also vor dem Schreiben, ob 30,7 KB (neues `dbx` 20260707) in die
11 KB freien efivars passen.

Die naheliegende Vermutung `efi_no_storage_paranoia` (Kernel-Schutz) war
**falsch** – getestet am 2026-11-24, Parameter aktiv, Fehler unverändert.
Parameter daher wieder entfernt (Live + `hosts/nex/kernel-cmdline`).

**Entscheidung: Update auslassen.** `bootctl status` zeigt
`Secure Boot: disabled`; die dbx-Liste wird nur bei aktivem Secure Boot
ausgewertet und schützt vor widerrufenen, aber noch gültig signierten
Bootloadern (BlackLotus-Klasse). Ohne Secure Boot hat sie keine Wirkung.
Dazu ist das NVRAM zu 93 % voll – ein erzwungener Schreibversuch
(`IgnoreEfivarsFreeSpace=true`) bringt nur Risiko ohne Nutzen.

**Falls später doch gebraucht** (z. B. wenn Secure Boot aktiviert wird):
`IgnoreEfivarsFreeSpace=true` in `/etc/fwupd/fwupd.conf`, dann
`fwupdmgr update`. Nötigen Puffer schafft am ehesten ein BIOS-Update
(Lenovo, räumt den Variablenspeicher neu auf) – für 82JU derzeit keins
verfügbar.

---

## 9. GC7 auf 2-Kanal umgebaut (2026-11-25, nex)

> **Historisch:** Der 2-Kanal-Umbau wurde in §20 aufgehoben; Skript und
> Service heissen seit 2026-12-17 `gc7-setup` / `gc7-setup.service` (§23).

### Warum
Im `pro-audio`-Profil liefert der GC7 zwei Playback-PCMs (Game bis 8ch,
Voice 2ch). SURR lässt sich am Gerät nicht abschalten; bei SURR=0 werden die
8 Kanäle auf Front kollabiert, was bei Side L/R hörbar „blechern" klingt.
Für ein Stereo-Headset (MMX 330 Pro) ist 8ch ohnehin nicht nötig – die Ortung
kommt aus der Spiel-Engine.

### Was jetzt läuft
- **Profil:** `output:analog-stereo+input:analog-stereo` (2ch Game + Mikro),
  erzwungen über `device.profile.priority.rules` in `90-gc7.conf`.
- **EQ-Kette:** 2 Kanäle statt 8, Ziel ist der `analog-stereo`-Node
  (`99-gc7-eq.conf`).
- **Voice-Sink:** neues Skript `gc7-2ch-setup` öffnet das zweite PCM
  (`hw:<card>,1`) als eigenen Sink **`gc7_chat`** über
  `api.alsa.pcm.sink`. Damit hat der GameVoice-Knopf wieder zwei Ströme zum
  Mischen (Game = analog-stereo, Voice = gc7_chat).
- **Autostart:** `gc7-2ch.service` (systemd *user*, `default.target`) setzt
  Profil, legt den Voice-Sink an und lässt `effect_input.gc7_eq` als
  Default-Sink stehen.
- **Discord** muss auf **GC7 Voice (Chat)** geroutet werden.

### Dateien
| Datei | Zweck |
|---|---|
| `hosts/nex/config/etc/pipewire/pipewire.conf.d/99-gc7-eq.conf` | 2ch-EQ-Kette → analog-stereo |
| `hosts/nex/config/etc/wireplumber/wireplumber.conf.d/90-gc7.conf` | Profil-Priorität + Node-Props |
| `hosts/nex/config/usr/local/bin/gc7-2ch-setup` | Profil + Voice-Sink |
| `hosts/nex/config/etc/systemd/user/gc7-2ch.service` | Start beim Login |

### Verifiziert
```
pactl list short sinks
  39  effect_input.gc7_eq       2ch  (default)
  68  ...GC7....analog-stereo   2ch  (Game)
  92  gc7_chat                  2ch  (Voice)
```
`pw-link -l`: EQ-Ausgang FL/FR → GC7 `analog-stereo` FL/FR.
Test mit zwei Tönen (440 Hz Game / 880 Hz Chat): beide gleichzeitig hörbar,
GameVoice-Knopf verschiebt die Balance (bestätigt 2026-11-25).

### Rollback
```bash
sudo cp /etc/pipewire/pipewire.conf.d/99-gc7-eq.conf.bak-2026-11-25 ...
sudo cp /etc/wireplumber/wireplumber.conf.d/90-gc7.conf.bak-2026-11-25 ...
systemctl --user disable --now gc7-2ch.service
pactl set-card-profile alsa_card.usb-…-03 pro-audio
systemctl --user restart pipewire pipewire-pulse wireplumber
```
Git: `git revert` des Umbau-Commits.

### Grenzen
- Kein 8ch/Surround-Einspeisung mehr – Spiele senden Stereo; In-Game-HRTF
  oder Engine-Panning übernimmt die Ortung.
- SURR/BASS/TREBLE bleiben Geräte-seitig; „aus" ist weiterhin kein Bypass.
- Hi-Res bleibt global 48k (PipeWire-Graph), unabhängig vom Profil.

---

## 10. QEMU-Test `benny` und drei Installer-Bugs (2026-11-25)

Test: `hosts/benny` auf 30-GB-qcow2, UEFI, serielle Konsole, kompletter
Durchlauf inkl. `post.sh` (Edge, ASM-Fork, Boosteroid). Dabei drei Fehler
gefunden, die auch **lion-pc** bzw. bestehende Installationen betreffen.

### 10.1 `arch-chroot` maskiert `/tmp`
AUR- und lokale PKGBUILD-Builds liefen unter `/tmp`:

```
chown: cannot access '/tmp/build-arctis-sound-manager-fork'
error: '/tmp/aur-boosteroid/*.pkg.tar.zst': could not find or read package
```

`arch-chroot` überdeckt `/tmp`; das Host-Skript sieht ein anderes Verzeichnis
als der Build im Chroot. Fix: Builds liegen unter **`/var/tmp/<name>`**
(persistent, nicht maskiert). `REPO_DIR` wird absolut aufgelöst und die Kopie
verifiziert.

### 10.2 `cp -a src/. dest/` überschreibt die Attribute von `dest`
`cp -a shared/home/. /home/<user>/` setzt Besitzer/Modus von `dest` auf die
des **Quellverzeichnisses**. Der Reset stand nur im `profile/home`-Zweig –
bei Hosts ohne eigenes `home/` (benny) blieb `/home/benny` deshalb
`root:root 775`.

Folgen:
- `uv`/`makepkg`: `Permission denied` beim Cache (`~/.cache/uv`)
- `sshd` (StrictModes): `authorized_keys` wird verweigert →
  `Permission denied (publickey)`, obwohl der Key stimmt

Fix: `chown -R user:user` + `chmod 750` passieren jetzt **immer** nach dem
Kopieren von `shared/home` und `profile/home`.

### 10.3 multilib nur im Live-System aktiviert
`enable_multilib` lief nur auf dem Live-System (für pacstrap). Die
`pacman.conf` im Ziel kommt frisch aus dem `pacman`-Paket, dort ist
`[multilib]` auskommentiert. Ergebnis: lib32-Pakete sind installiert, aber
das Repo ist auf dem Zielsystem **aus** – Steam-Updates würden brechen.

Fix: `enable_multilib "$TARGET/etc/pacman.conf"` zusätzlich nach pacstrap.

Bestehende Systeme (lion) nachziehen:
```bash
sudo sed -i '/^#\[multilib\]/,/^#Include/ s/^#//' /etc/pacman.conf
grep -A2 '^\[multilib\]' /etc/pacman.conf
```
`nex` wurde live bereits umgestellt.

### Ergebnis (nach den Fixes)
- `post.sh`: „alles installiert" ohne Warnung
  (Edge, `arctis-sound-manager 1.4.27+fork.3`, `boosteroid 1.10.24`)
- Home `benny:benny 750`, SSH-Login per Key funktioniert
- `systemctl --failed`: leer; sshd/greetd/NetworkManager aktiv,
  `nftables` enabled (oneshot, `inactive (dead)` ist normal)
- `vulkan-intel`, `libva-intel-driver`, `lib32-*` installiert;
  `[multilib]` aktiv
- ASM-User-Units vorhanden und per Wants-Symlink aktiviert
- `/gaming` als btrfs-Subvolume, Flatpak/Flathub inkl. Key-Refresh-Timer

## 11. VT blitzt beim Login auf (Greeter → Session)

**Symptom:** Nach dem Login sind ca. eine Sekunde lang Boot-/Statusmeldungen
zu sehen, bevor Umbriel zeichnet.

**Messung (nex, 2026-11-26)** – Journal-Zeitstempel um den Login:

| Zeit | Ereignis |
|---|---|
| 15.604 | Greeter bestätigt `start_session`, zeichnet nicht mehr |
| 15.769 | PAM-Session des Greeters geschlossen → VT fällt auf Textmodus zurück |
| 15.771 | PID1: `session-5.scope: Deactivated successfully` (auf `/dev/console`) |
| 15.797 | PID1: `Started Session 7 of User mortiferus` (auf `/dev/console`) |
| 15.894 | Umbriel startet, übernimmt logind/DRM |
| 16.842 | erster Frame (10-bit SDR, eDP-1) |

Die Textkonsole ist also rund eine Sekunde sichtbar – und PID1 schreibt genau
in diesem Fenster seine Statuszeilen auf `/dev/console` (= tty1). **Das** ist
der Inhalt, der aufblitzt, nicht das Boot-Log (der Puffer wird beim
Greeter-Start bereits geleert).

**Kein TTY-Unterschied zu NixOS:** nixpkgs setzt `terminal.vt = 1`
(`nixos/modules/services/display-managers/greetd.nix`), der greetd-Default für
`switch` ist `true` – identisch zur Arch-Config. Der Greeter läuft auf beiden
Systemen auf VT1.

**Fix:**
1. `/etc/systemd/system/greetd.service.d/10-clear-vt.conf`
   - `ExecStartPre=kill -s RTMIN+21 1` → PID1-Statusausgabe auf der Konsole
     aus (dokumentierter systemd-Schalter für `systemd.show_status`)
   - `ExecStopPost=kill -s RTMIN+20 1` → beim Beenden von greetd wieder an
   - zusätzlich VT-Puffer beim Greeter-Start leeren

   Der Boot davor bleibt unverändert sichtbar (OK/WARN/FAIL), das Journal ist
   nicht betroffen.
2. `/etc/systemd/user/umbriel.service.d/20-clear-vt.conf` leert den VT-Puffer
   als letzte Absicherung direkt vor und nach dem ersten Frame.
3. Die Wrapper in `/usr/local/bin` (`noctalia-greeter-session`,
   `start-umbriel`) leeren den Puffer zusätzlich beim Greeter-Ende bzw. vor
   dem Session-Start.

**Prüfen:**
```bash
systemctl show -p ShowStatus --value   # no (ab greetd-Start)
sudo cat /dev/vcs1 | tr -d '\0'        # leer
```

**Rückgängig:** `sudo kill -s RTMIN+20 1` (Statusmeldungen wieder an) und die
beiden Drop-ins entfernen.

## 12. grub-btrfs: doppelte Regenerierung → fehlgeschlagene Unit

**Symptom (benny, 2026-11-26):** `systemctl --failed` zeigt
`grub-btrfs-snapper.service`; im Journal nach jedem Paket-Update:

```
Starting Regenerate grub-btrfs.cfg...
Detecting snapshots ...
mv: der Aufruf von stat für '/boot/grub/grub-btrfs.cfg' ist nicht möglich:
Datei oder Verzeichnis nicht gefunden
Failed to start Regenerate grub-btrfs.cfg.
```

**Ursache:** Der Installer aktivierte **beide** Regeneratoren:
- `grub-btrfsd.service` (Daemon, `--syslog`, überwacht `/.snapshots`)
- `grub-btrfs-snapper.path` (`PathModified=/.snapshots` → eigener Service)

Beide schreiben dieselbe Datei. Nach einem Snapshot (pacman/paru) laufen sie
parallel, einer verliert das Rennen um den `mv`.

**Fix:** nur der Daemon. `lib/extras.sh` aktiviert `grub-btrfsd.service` und
deaktiviert `grub-btrfs-snapper.path`.

Bestehende Systeme nachziehen:
```bash
sudo systemctl disable --now grub-btrfs-snapper.path
sudo systemctl reset-failed grub-btrfs-snapper.service
sudo systemctl restart grub-btrfsd
systemctl --failed            # leer
```

Verifiziert auf benny: `sudo snapper -c root create -d test` →
`grub-btrfs.cfg` wird neu erzeugt, kein Fehler. (Test-Snapshot danach löschen.)

## 13. bazaar-git: Unit startet nicht (BusName passt nicht)

**Symptom (lion-pc, 2026-11-26):** `systemctl --failed` zeigt
`io.github.kolunmi.Bazaar.service`; im Journal:

```
(bazaar-daemon): Idle, but auto update is on so staying alive
io.github.kolunmi.Bazaar.service: start operation timed out. Terminating.
```

**Ursache:** Die Unit (aus `bazaar-git 0.10.0`) ist `Type=dbus` mit
`BusName=io.github.kolunmi.Bazaar`. Der Daemon mit `--no-window` belegt aber
nur `io.github.kolunmi.Bazaar.SearchProvider`. systemd wartet 60 s auf den
Namen und killt den Prozess.

**Fix:** Drop-in `shared/config/etc/systemd/user/`
`io.github.kolunmi.Bazaar.service.d/10-type-simple.conf`:

```ini
[Service]
Type=simple
BusName=
```

Damit läuft der Daemon (Hintergrund-Auto-Update) weiter; die GUI startet
unverändert über die D-Bus-Aktivierung (`/usr/share/dbus-1/services`).
Entfernen, sobald upstream Unit und Daemon wieder zusammenpassen.

Bestehende Systeme: Datei nach `/etc/systemd/user/…/` bzw.
`~/.config/systemd/user/…/` legen, dann `systemctl --user daemon-reload`,
`reset-failed`, `start`.

## 14. Boosteroid startet nicht aus dem Menü (Leerzeichen im Exec-Pfad)

**Symptom (benny, 2026-11-26):** Klick auf den Menüeintrag bewirkt nichts.

**Ursache:** Der Client schreibt sich seinen eigenen Eintrag nach
`~/.local/share/applications/Boosteroid.desktop`, mit **unquoted** Pfad:

```
Exec=/home/benny/.local/share/Boosteroid Games S.R.L./Boosteroid/Boosteroid
```

Laut Desktop-Spec wird die `Exec`-Zeile an Leerzeichen zerlegt. Der Starter
sucht dann `/home/benny/.local/share/Boosteroid` (existiert nicht) und beendet
sich ohne Meldung.

**Fix:** Anführungszeichen setzen:

```
Exec="/home/benny/.local/share/Boosteroid Games S.R.L./Boosteroid/Boosteroid"
```

Datei sichern, Zeile ersetzen, fertig – kein `QT_QPA_PLATFORM` nötig.

**Wichtig zur Einordnung:** Der Client (1.11.29) bringt Qt **nur mit dem
xcb-Plugin** mit, läuft also immer über Xwayland. `DISPLAY=:0` setzt Umbriel
für gestartete Apps korrekt; `QT_QPA_PLATFORM=wayland` aus der Session wird
ignoriert (Plugin nicht vorhanden). Ein Zwang auf `xcb` ist daher **nicht**
nötig.

**Wenn es wiederkommt:** Der Client kann die Datei bei einem Update neu
schreiben. Dann dieselbe Zeile erneut quoten.

## 15. Installer-Nachträge (2026-11-26)

Damit Neuinstallationen den Stand der drei Hosts abbilden:

- `lib/extras.sh`: Bazaar-Autostart wird angelegt
  (`~/.config/systemd/user/graphical-session.target.wants/`), weil die Unit
  keinen `[Install]`-Abschnitt hat (§13). grub-btrfs: nur der Daemon (§12).
- `shared/config`/`hosts/benny/config`: Login-Fix (§11), Bazaar-Drop-in (§13),
  Boosteroid-Wrapper.
- `hosts/benny/home`: Umbriel-Config (Noctalia-Autostart, Outputs) und
  `Boosteroid.desktop` mit gequotetem `Exec` (§14).
- `hosts/benny/post.sh`: AUR-Pakete (heroic, naps2, ookla) und Boosteroid-
  Aktualkopie nach `$HOME`.
- `shared/packages.list`: `speedtest-cli` entfernt, `opencode` nur bei
  `nex`/`benny`.

## 16. UPnP-Spiele: eingehend für `app.slice` (2026-12-06)

**Problem:** Die Host-Firewall hat `policy drop`. UPnP öffnet nur die
FritzBox; die weitergeleiteten Pakete wurden am Host verworfen. SSDP war
bereits per `udp sport 1900 accept` gefixt, eingehende Spiel-Verbindungen
fehlten aber.

**Regel:** eine Hilfskette `appslice` im `inet filter`-Table, in die die
`input`-Kette springt. Befüllt wird sie beim Login mit (alle Hosts, UID 1000):

```
socket cgroupv2 level 4 "user.slice/user-1000.slice/user@1000.service/app.slice" accept
```

- Gilt für IPv4 und IPv6.
- Erlaubt eingehend nur Sockets aus der Desktop-Sitzung (`app.slice`);
  Systemdienste (`sshd` usw.) liegen außerhalb und bleiben gesperrt.
- `level 4` trifft `…/user@1000.service/app.slice` und alle darunter
  liegenden Scopes (Steam, Heroic, Lutris, Bedrock/Wine, …).

**Wichtig – nicht direkt in `nftables.conf`:** `nft` löst den cgroup-Pfad
beim Laden in eine cgroup-ID auf. Beim Boot existiert `app.slice` noch
nicht; dadurch scheiterte `nftables.service` mit
`Could not parse cgroupsv2 path` – und die **komplette Firewall blieb aus**
(2026-12-06). Außerdem ändert sich die ID bei jedem neuen Login.

Deshalb:

- `nftables.conf` legt nur die leere Kette `appslice` + `jump appslice` an.
- `/usr/local/bin/nft-appslice` flusht die Kette und setzt die Regel neu.
- `nftables-appslice.service` hängt per `WantedBy=user@1000.service` am
  User-Manager und läuft einmal pro Login, nachdem `app.slice` existiert.
  Kein Watcher, kein Timer, kein Daemon.
- Drop-in `nftables.service.d/10-appslice.conf`: `RemainAfterExit=yes`,
  `ExecStartPost` (falls die Session schon existiert) und `ExecReload`
  (Basisregeln + app.slice-Regel).

Ein erster Versuch mit `*.path`/`PathExists` auf dem cgroupfs scheiterte:
Die ständigen cgroupfs-Events triggerten den Oneshot bis zum Start-Limit.
Der User-Manager-Start ist der stabile, einmalige Auslöser.

**Verifiziert auf nex (2026-12-06):**

- TCP und UDP von lion (192.168.178.21) an einen Listener in `app.slice`:
  HTTP 200 bzw. UDP-Echo.
- Gegenprobe: Listener in `system.slice` → TCP-Timeout, UDP keine Antwort.
- `systemctl reload nftables` und erneutes Auslösen der Path-Unit stellen
  die Regel korrekt wieder her.
- `nft` 1.1.7, Kernel 7.3.6.

**FritzBox:** Die 6690 Cable kann IPv4 (`WANIPConnection:1`) und IPv6
(`WANIPv6FirewallControl:1`, `InboundPinholeAllowed=1`). Kein Exposed Host
nötig; die Box bleibt die Grenze nach außen. IPv6-Pinholes setzen voraus,
dass das Spiel sie selbst anfordert – sonst bleibt es bei einer manuellen
Ausnahme.

**Ausnahmen:** Spiele ohne UPnP (z. B. Minecraft Bedrock bei direkter
IP-Verbindung) brauchen weiterhin eine manuelle Freigabe in der Box
(UDP 19132). Xbox-Live-Multiplayer läuft über Relays und braucht nichts.

**Deploy:** `apply-config` bzw. `arch-apply`, danach einmalig
`sudo systemctl enable nftables-appslice.service` und
`sudo systemctl restart nftables`. Spätere Änderungen über
`sudo systemctl reload nftables` (nicht mehr direkt `nft -f`).

Beim Umstieg von der alten Path-Unit zusätzlich:
`sudo systemctl disable --now nftables-appslice.path`,
`/etc/systemd/system/nftables-appslice.path` löschen (apply-config löscht
nichts) und `sudo systemctl daemon-reload`.

## 18. WLAN nach dem Boot: AP lehnt Assoziation kurz ab (Status 30)

**Symptom:** Nach einem Reboot ist WLAN getrennt; manuelles Verbinden
funktioniert. Im Kernel-Log (nex, 2026-12-06):

```
wlan0: RX AssocResp ... (capab=0x1011 status=30 ...)
wlan0: ... rejected association temporarily; comeback duration 292 TU (299 ms)
wlan0: association with ... timed out
```

**Bedeutung:** 802.11-Status 30 = „Association request rejected temporarily;
try again later". Die FritzBox (6-GHz/WPA3-BSS, Intel AX210) lehnt die erste
Assoziation kurz ab; der Client versucht 3× sofort und läuft in den Timeout.

**Kein Client-/NM-/Firewall-Problem:** iwd versucht es danach automatisch
weiter (Scans im ~15-s-Rhythmus), NM übernimmt die Verbindung. Test auf nex:
Nach WLAN aus/ein war NM 15 s später automatisch verbunden.

**Maßnahme:** `connection.autoconnect-retries=0` (unbegrenzt) im NM-Profil
`Mortiferus6` gesetzt. Bei erneutem Auftreten einfach ~15–30 s warten statt
WLAN aus/ein zu schalten – der Radio-Toggle bricht den laufenden Retry ab.
iwd-Autoconnect lässt sich nicht per `iwctl` abschalten, solange NM das
Profil verwaltet (NM schreibt die Datei neu); für dieses Problem ist das
auch nicht nötig.

**Falls es häufiger auftritt:** Verbindung testweise auf 5 GHz festnageln
(`nmcli connection modify Mortiferus6 802-11-wireless.band a`) oder in der
FritzBox Band-Steering/Autokanal prüfen. Bisher nur zweimal beobachtet
(2026-11-27, 2026-12-06).

## 19. btrfs-balance: `-dusage=5` ohne Leerzeichen (2026-12-07)

**Symptom:** `btrfs-balance.service` failed direkt nach dem Boot:

```
btrfs balance start: exactly 1 argument expected, 2 given
ExecStart=/usr/bin/btrfs balance start -d usage=5 /
```

**Ursache:** btrfs-progs v7.3 verlangt die Filter direkt am Schalter
(`-dusage=5`, kein Leerzeichen zwischen `-d` und `usage=…`).

**Fix:** In `lib/extras.sh` (Unit-Erzeugung) und in der Live-Unit:

```
ExecStart=/usr/bin/btrfs balance start -dusage=5 /
```

Danach `systemctl daemon-reload` und `systemctl reset-failed
btrfs-balance.service`. Testlauf auf nex: `Done, had to relocate 8 out of
51 chunks`, Status 0. Betroffen waren nex und benny; lion hat dieselbe Unit
(gleicher Installer), war beim Fix aber offline.

## 17. GRUB-Theme: Schriften ohne Leerzeichen (2026-12-06)

**Symptom:** `grub-mkconfig` meldet:

```
grub-mkrelpath: Fehler: Kanonischer Pfad von »…/themes/unholy-angels/DejaVu«
konnte nicht ermittelt werden.
```

Die erzeugte `grub.cfg` enthält leere `loadfont ($root)`-Zeilen, und das Theme
zeigt statt DejaVu Sans 22 den GRUB-Fallback `Unifont Regular 16`.

**Ursache:** `/etc/grub.d/00_header` lädt alle `*.pf2` aus dem Theme-Ordner,
übergibt den Pfad aber ungequotet an `grub-mkrelpath`. Leerzeichen im
Dateinamen zerschneiden den Pfad.

**Fix:** PF2-Dateien ohne Leerzeichen erzeugen bzw. umbenennen. Der interne
PFF2-Name bleibt unverändert (`DejaVu Sans Regular 22`), daher braucht
`theme.txt` keine Änderung. `lib/boot.sh` erzeugt jetzt
`DejaVuSans-Regular-22.pf2`, `DejaVuSans-Regular-16.pf2` und
`DejaVuSansMono-Regular-16.pf2`.

```
mv "…/DejaVu Sans Regular 22.pf2"      "…/DejaVuSans-Regular-22.pf2"
mv "…/DejaVu Sans Regular 16.pf2"      "…/DejaVuSans-Regular-16.pf2"
mv "…/DejaVu Sans Mono Regular 16.pf2" "…/DejaVuSansMono-Regular-16.pf2"
grub-mkconfig -o /boot/grub/grub.cfg
```

Betrifft nur bestehende Systeme – `apply-config` verwaltet `/boot` bewusst
nicht. Umgesetzt auf nex und benny; lion per Hand (sudo).

---

## 20. GC7: 7.1 zurueck + volle Lautstaerke (2026-12-17, nex)

**Symptom:** Der GC7 ist unter Linux deutlich leiser als unter Windows.

**Ursachen (live gemessen/geprueft):**
- Der Hardware-Mixer des GC7 stand auf `-25,02 dB` (`Speaker` und `Headset`
  = 587/854); der PipeWire-Sink spiegelte das als `38 % / -25,02 dB`.
- Die AutoEQ-Kette (MMX 330 Pro) zog zusaetzlich `Preamp: -9.3 dB`
  (Messung mit 1-kHz-Sinus: ca. 3 dB zusaetzlich zu den Filtern).
- Zusammen ca. 34 dB Pegelverlust gegenueber der Windows-Referenz
  (dort 100 % / 0 dB, ohne APO/EQ).

**Fix:**
- `99-gc7-eq.conf` und `mmx330-filters.txt` entfernt – die Games laufen
  wieder direkt auf den GC7 (wie unter Windows mit `usbaudio2.sys` ohne EQ).
- Profil zurueck auf `output:analog-surround-71+input:analog-stereo`
  (8ch/24 Bit, UAC2 Altsetting 6, Kanalmap FL FR RL RR FC LFE SL SR).
  Der 2-Kanal-Umbau vom 2026-11-25 ist damit aufgehoben.
- `gc7_chat` auf `hw:<card>,1` bleibt als eigener Voice-Sink fuer ChatMix.
- `gc7-setup` (damals `gc7-2ch-setup`) setzt beim Login Profil und
  Default-Sink. Die urspruengliche Pegel-Forcierung auf 100 %/0 dB wurde
  spaeter entfernt, weil sie den GC7-Knopf uebersteuerte (§24); der
  Lautstaerkegewinn bleibt durch den entfernten EQ-Preamp (-9,3 dB) und das
  korrekte 7.1-Gerät erhalten.
- `90-gc7.conf`: Profilprioritaet auf 7.1, `GC7 Game (7.1)` ohne erzwungene
  2ch-Kanalmap, Suspend aus + Headroom 512.

**Verifiziert:**
```
pactl get-default-sink
  alsa_output.usb-Creative_Technology_Ltd_Sound_Blaster_GC7_...analog-surround-71
pactl list short sinks
  ...analog-surround-71  8ch  S24LE 48000
amixer -c 0 sget Speaker | Headset
  Playback 854 [100%] [0.00dB] [on]
/proc/asound/card0/stream0 (waehrend 8ch-Testton)
  Altset = 6, S24_3LE, 8 Kanale, 48000 Hz
```

---

## 21. Legion AI Engine (`IntelligentSubMode`) unter Linux (2026-12-17, nex)

**Ziel:** Windows-LLT-Verhalten ohne LLL/Performance-Modus:
Balanced (weisse LED) + `IntelligentSubMode=1` + `nvidia-powerd` -> GPU darf
bis ca. 130 W statt ca. 115 W ziehen.

**Was auf nex vorhanden war:**
- Kernel `7.3.8-arch1-1` mit Mainline `lenovo_wmi_gamezone`;
  `platform_profile` unterstuetzt `low-power balanced performance custom`,
  aktiv `balanced`.
- `nvidia-powerd` enabled/aktiv; `dkms` + `linux-headers` vorhanden.
- `IntelligentSubMode` (WMI-Methode 57/58, GUID
  `887B54E3-DDDC-4B2C-8B88-68A26A8835D0`) fehlte.
- Mainline exponiert keine CPU-/GPU-Powerlimits oder Fan-Tabelle -> LLL
  bleibt fuer Custom/Fan optional, fuer AI nicht noetig.

**Umgesetzt:**
- DKMS-Modul `legion_ai_mode` unter
  `hosts/nex/config/usr/src/legion-ai-mode-1.0/` (`legion_ai_mode.c`,
  `Makefile`, `dkms.conf`); legt `/proc/legion_ai_mode` an.
- `hosts/nex/config/usr/local/bin/legion-ai-mode-setup` +
  `legion-ai-mode-dkms.service`: registriert/baut das Modul bei Bedarf per
  DKMS und laedt `legion_ai_mode` beim Boot.
- `bin/apply-config`: `/usr/src` (und `/usr/lib/systemd/system-sleep`) in die
  erlaubten Systempfade aufgenommen, damit Modulquelle/Sleep-Hook beim Apply
  nicht uebersprungen werden; `dkms` in `hosts/nex/packages.list`; Installer
  aktiviert den Service in `lib/extras.sh`.
- `legion-ai-apply` (root): prueft Netzteil, setzt `balanced`, schreibt
  `IntelligentSubMode=1`, startet `nvidia-powerd`.
- `legion-ai-restore`: schreibt `IntelligentSubMode=0`.
- `game-performance` auf nex ersetzt (nur nex-Datei; benny/lion behalten
  ihren Performance-Wrapper): gleiche Nutzung wie vorher, aber Balanced +
  AI statt Performance + Helligkeit/Inhibit; beim Beenden SubMode 0,
  Balanced und 80 % Helligkeit.

**Live getestet:**
- `make` gegen `7.3.8-arch1-1`: baut fehlerfrei; `insmod`/`rmmod` sauber.
- `/proc/legion_ai_mode`: Get liefert `0`; `echo 1` -> `1`, `echo 0` -> `0`.
- `sudo legion-ai-apply`: `balanced`, AI `1`, `nvidia-powerd` active;
  `legion-ai-restore`: AI `0`.
- `game-performance sleep 6`: waehrenddessen AI `1`, balanced, Helligkeit
  100 %; danach AI `0`, balanced, Helligkeit 80 %.
- DKMS: `legion-ai-mode/1.0, 7.3.8-arch1-1, x86_64: installed`.
- Hinweis: `glxgears`/leichte OpenGL-Last verifiziert das Schalten, nicht
  die volle 130-W-Leistungsaufnahme; dafuer unter Last am Netzteil
  `nvidia-smi --query-gpu=power.limit,power.draw,utilization.gpu,temperature.gpu --format=csv`
  beobachten.

---

## 22. Installer-Picker: Windows-NVMe (NTFS ohne Label) fehlte (2026-12-17, nex)

**Symptom:** Im interaktiven Installer tauchte die Samsung-NVMe mit
NTFS-Partition nicht im Spiele-Platten-Picker auf; Formatieren war so nicht
auswaehlbar.

**Ursache:** `pick_gaming` las `lsblk -ln -o NAME,SIZE,FSTYPE,LABEL,TYPE`
mit `read -r`. Bei leerem `LABEL` (Windows-NTFS-Partition ohne Label) bzw.
leerem `FSTYPE` (ganze Platte) fallen die leeren Spalten weg, `TYPE` rutscht
in ein anderes Feld -> `case "$type"` verwarf den Eintrag.

**Fix:** `pick_gaming` nutzt jetzt `lsblk -P -o ...` (`KEY="value"`) und
liest die Felder per Regex aus; damit erscheinen auch Platten/Partitionen
mit leeren Feldern (inkl. ganzer NVMe und der unbenannten NTFS-Partition).
Das bestehende ISO holt bei `install-arch` das komplette Repo von `main`
(online) – der Fix ist dort sofort aktiv. Nur der Offline-Fallback nutzt die
eingebettete Fassung; dafuer ein neues ISO bauen (oder nicht-interaktiv
`--gaming <dev> --format-gaming`).

---

## 23. GC7: Auto-Setup nach Resume/Replug + sauberer Name (2026-12-17, nex)

**Problem:** Beim Standby verliert der GC7 Strom/LEDs und wird danach neu
erkannt. `gc7-setup` lief bisher nur beim Login; nach Resume/Replug konnte
das 7.1-Profil, `gc7_chat`, der Default-Sink oder der Pegel (Hardware wieder
-25 dB) fehlen.

**Umbau:**
- `gc7-2ch-setup` -> `gc7-setup`, `gc7-2ch.service` -> `gc7-setup.service`
  (historischer 2ch-Name entfernt; Symlink `default.target.wants` neu).
- `gc7-setup` wartet auf PipeWire/GC7, zerstoert einen alten `gc7_chat`-Node
  und legt ihn mit der aktuellen Karten-ID neu an (wichtig bei neuer
  Karten-Indexierung nach Replug), setzt 7.1-Profil + Default-Sink.
  **Pegel werden nicht mehr angefasst** (GC7-Knopf/Hardware-Volume bleibt
  gueltig, siehe §24).
- **udev:** `99-gc7.rules` setzt bei USB-`add` zusaetzlich
  `TAG+="systemd", ENV{SYSTEMD_WANTS}+="gc7-resume-setup.service"`
  (Hotplug/Resume).
- **systemd-sleep:** `/usr/lib/systemd/system-sleep/50-gc7-resume` startet
  nach `post` asynchron `gc7-resume-setup.service` (nicht blockieren, weil
  `user.slice` waehrend der Hooks eingefroren ist).
- **`gc7-resume-setup.service` -> `/usr/local/bin/gc7-resume`:**
  wartet bis 8 s auf den GC7, ruft bei fehlender Karte
  `gc7-reset --if-missing` (USB-Replug), wartet erneut und startet dann
  `gc7-setup.service` im User-System via `runuser` neu; Logs via `logger -t
  gc7-resume` (Journal).
- `bin/apply-config` erlaubt zusaetzlich `/usr/lib/systemd/system-sleep/*`.

**Live verifiziert:**
- `systemctl --user restart gc7-setup.service`: `gc7_chat` wird neu erzeugt
  (neue Sink-Instanz), 7.1/8ch Default-Sink; Pegel unveraendert (§24).
- `sudo gc7-resume`: Invocation-ID von `gc7-setup.service` wechselt,
  Journal `gc7-setup.service neu gestartet`.
- `udevadm trigger --action=add` auf dem GC7-USB-Device: startet
  `gc7-resume-setup.service`, User-Setup wird neu gestartet.
- Sleep-Hook direkt (`50-gc7-resume post suspend`) getestet: gleiches
  Ergebnis. Echter Suspend/Resume-Test bleibt dem naechsten Standby
  vorbehalten; Logs zeigen `gc7-resume` im Journal.

---

## 24. GC7: Pegel-Forcierung entfernt – GC7-Knopf bleibt gueltig (2026-12-17)

**Symptom:** Nach Login/Resume/Replug stellte `gc7-setup` den Sink auf
100 % / 0 dB und uebersteuerte damit den GC7-Hardware-Knopf (z. B. 20 %
am Geraet) -> Lautstaerke-Schock an Headset/Lautsprechern; erst Drehen auf
0 und wieder hoch synchronisierte Linux.

**Ursache:** `gc7-setup` rief `pactl set-sink-volume ... 100%` sowie
`amixer ... Speaker/Headset 0dB unmute` auf. PipeWire nutzt beim GC7 den
Hardware-Volume-Control (`HW_VOLUME_CTRL`), der Aufruf schrieb also den
Knopfwert auf Maximum.

**Fix:** Alle Pegel-/Mute-Schreibzugriffe aus `gc7-setup` entfernt. Linux
liest den echten GC7-Wert (ALSA `Speaker`/`Headset` bzw. PipeWire-Sink)
und laesst ihn unveraendert; `gc7-setup` macht nur noch 7.1-Profil,
`gc7_chat` und Default-Sink. Der Lautstaerkegewinn bleibt durch den
entfernten MMX-330-Preamp (-9,3 dB) und den direkten 7.1-Pfad.

**Verifiziert:** Bei laufendem GC7 (Knopf z. B. 25 % / -35,88 dB) vor/nach
`systemctl --user restart gc7-setup.service` und `sudo gc7-resume`:
`Pactl`-Sink-Volume und `amixer Speaker/Headset` identisch; keine
Aenderung durch das Setup.

---

## 25. GC7-Diagnose `gc7-check` (read-only, 2026-12-17)

Damit kuenftige Lautstaerke-/Detailprobleme nachvollziehbar bleiben, gibt es
`/usr/local/bin/gc7-check` (`hosts/nex/config/usr/local/bin/gc7-check`).
Das Skript aendert nichts und prueft:

- GC7-Karte in `/proc/asound/cards`, Default-Sink, Sink-Liste
- Sink-Pegel vs. ALSA `Speaker`/`Headset` (dB-Vergleich; warnt bei
  Abweichung/Zusatzdaempfung) und `gc7_chat`
- Filter/EQ: alte `99-gc7-eq.conf`/`mmx330-filters.txt`, geladene
  `filter-chain`-Module, virtuelle EQ-Sinks
- Stream: `stream0`-Status/Altset + aktives Format aus `hw_params`
- aktive Streams inkl. App-Volume/Mute
- WirePlumber `default-profile`/`default-routes`, `gc7-setup`-Status und
  letzte `gc7-resume`-Journalmeldungen
- Fazit mit Warnungszaehler (Exit 0 = sauber, 1 = Warnungen)

**Beispiel aktuell:** 7.1/8ch `s24le`/`S24_3LE` 48 kHz, Altset 6,
Default `analog-surround-71`, Sink- und Speaker-dB identisch
(`-14,24 dB`), keine EQ-Dateien/Filter, Firefox-Stream 100 %/0 dB,
`gc7-setup` enabled/active, `Fazit: alles unauffaellig (0 Warnungen)`.

---

## 26. AdGuard DNS `lion-pc`: Jugendschutz ueber IPv6/DoT (2026-12-17, vorbereitet)

> **Abgeloest 2026-12-23 durch Control D `Kids Profile`, siehe §34.**

**Ziel:** `lion-pc` (10-jaehriger Nutzer) bekommt festen AdGuard-DNS mit
Jugendschutz; der Server wird im AdGuard-Dashboard als `lion-pc` gefuehrt
(Server-ID `eef4365c`).

**AdGuard-Server `lion-pc`:**
- Blocklisten: AdGuard DNS-Filter, Peter Lowe's Blocklist, HaGeZi's Normal
  Blocklist, OISD Blocklist Small (4/4 aktiv; erste 3 wie FritzBox, OISD
  zusaetzlich; auch auf dem AdGuard-Server `FritzBox` wurde OISD Small
  ergaenzt -> dort ebenfalls 4/4)
- Sicherheit: aktiv; Bösartige/Phishing/Betrug, neu registrierte Domains,
  Typosquatting, IDN-Homograph alle an
- Kindersicherung: aktiv; Erwachsenen-Websites blockiert, Sichere Suche an,
  YouTube eingeschraenkter Modus an
- Blockierte Kategorien (Kindersicherung): Alkohol/Tabak/Drogen,
  Anonymisierungsdienste/VPN/Proxys, Anstößige Inhalte, Dating,
  Gewalttätige Inhalte, Glücksspiel, Inhalte für Erwachsene, Waffen/
  Sprengstoffe/Pyrotechnik
- iCloud Private Relay, Firefox-Canary, Chrome-Preflight aktiv;
  IP-Adressen protokollieren aus
- Nicht blockiert: Spiele/Steam, Discord, YouTube allgemein, soziale Netze

**IPv4/IPv6:** Die vorhandene IPv4 ist am AdGuard-Konto bereits an den
Server `FritzBox` gebunden, daher nutzt `lion-pc` **IPv6-only**:
- DoT-Endpunkt: `2a10:50c0::ded:ff` (Port 853)
- SNI/Hostname: `lnx-eef4365c-lion--pc.d.adguard-dns.com` (Bindestrich im
  Gerätenamen wird per Link-Generator als `--` kodiert; Link:
  `tls://lnx-eef4365c-lion--pc.d.adguard-dns.com`)
- TLS-Handshake getestet: `Verification: OK` (`*.d.adguard-dns.com`, TLS 1.3)
- IPv4-Adresse `94.140.14.49` existiert, wird fuer lion aber nicht genutzt.
- DoT-Test vom 2026-12-17: `www.google.com` -> `forcesafesearch.google.com`,
  `www.pornhub.com`/`xvideos.com`/`redtube.com` -> `94.140.14.35`,
  `betway.com` -> `0.0.0.0` (Filter aktiv).

**Repo (`hosts/lion-pc/config/etc/systemd/resolved.conf.d/50-lion.conf`):**
`DNS=2a10:50c0::ded:ff#lnx-eef4365c-lion--pc.d.adguard-dns.com`,
`DNSOverTLS=yes`, `Domains=~.`, sonst `MulticastDNS=resolve`, `LLMNR=no`,
`DNSSEC=no`.

**Live auf lion-pc (2026-12-17):** `50-lion.conf` per `sudo arch-apply`
angewendet, NetworkManager-Profil `Mortiferus6` mit
`ipv4.ignore-auto-dns yes` + `ipv6.ignore-auto-dns yes`, danach
`systemd-resolved` neu gestartet. `resolvectl status`: Global nur
`2a10:50c0::ded:ff#lnx-eef4365c-lion--pc.d.adguard-dns.com`,
`+DNSOverTLS`, `DNS Domain: ~.`, Link `wlan0` ohne DNS/DefaultRoute.
`resolvectl query example.com` löst auf; `www.pornhub.com` liefert
`94.140.14.35` (blockiert). Hinweis: Die NM-Verbindungseinstellung
(`ignore-auto-dns`) ist im Live-Profil auf lion gespeichert; bei einer
Neuinstallation `nmcli connection modify` erneut ausfuehren bzw. spaeter
per Dispatcher automatisieren.

---

## 27. dconf-Warnung bei fastfetch/GTK auf nex (2026-12-17)

**Symptom:** `(process:...): dconf-WARNING **: unable to open file
'/etc/dconf/db/local': ...` (u. a. im Zusammenhang mit fastfetch).

**Ursache:** Shared Config bringt `/etc/dconf/profile/user` mit
`system-db:local` und `/etc/dconf/db/local.d/00-bazaar`, aber `dconf update`
lief im Installer nur in `extras_flatpak` (FLATPAK=1). Auf `nex` fehlte
daher die kompilierte `/etc/dconf/db/local`.

**Fix:** Live `sudo dconf update` ausgefuehrt (erzeugt `/etc/dconf/db/local`,
Warnung weg). Installer: `dconf update` aus `extras_flatpak` nach
`extras_services` verschoben, sodass es unabhaengig von FLATPAK laeuft,
sobald `etc/dconf/db/local.d` existiert.

---

## 28. WLAN-Check nex + Reflector-Bootlauf (2026-12-17)

**WLAN (`iwlwifi` Intel AX210, Firmware 89.a67023b2.0):**
- Power-Management aus: `iwlwifi power_save=N`, `iwlmvm power_scheme=1`,
  NetworkManager `wifi.powersave=2`; Bluetooth nicht verbunden/aus.
- Link: 6 GHz, 160 MHz HE, Signal -48 bis -51 dBm, Bitrate >1,4 Gbit/s;
  `tx failed=0`, `beacon loss=0`, `rx drop misc` nur ~160 von >336k Paketen,
  TX-Retries ~2-3 %.
- Ping-Tests: 60 Pakete 0 % Loss, Gateway avg 2,7 ms / max 5,2 ms; 25 Pakete
  über 24 s 0 % Loss, avg 2,8 ms / max 4,2 ms; Internet avg ~18 ms.
- Aktueller Boot: keine spontanen Disconnects; in früheren Boots nur
  `sleeping`/`unmanaged` (Suspend/Shutdown), keine iwlwifi-Fehler im Kernel.
- Bewertung: technisch stabil; falls subjektiv weiter auffällig, als naechstes
  Band testen (5 GHz/2.4 GHz statt 6 GHz/160 MHz) oder AP-Kanal prüfen.

**Reflector / Pacman-Mirrors:**
- Nach Neuinstallation war `/etc/pacman.d/mirrorlist` noch die unsortierte
  Standardliste (425 Server, Stand 2026-06-10). Der Boot-Lauf des Timers
  unterblieb, weil der Basis-Timer `RandomizedDelaySec=12h` hat und die
  Verzögerung auch auf `OnBootSec=3min` wirkte.
- `reflector.service` manuell ausgefuehrt: 30 Mirrors nach Rate sortiert
  (Top: `frankfurt.mirror.pkgbuild.com`, `mirrors.xtom.de`, ...), Stand
  2026-12-17 15:11.
- Drop-in `reflector.timer.d/50-boot.conf` um `RandomizedDelaySec=0`
  ergaenzt; damit laeuft der Boot-Lauf beim naechsten Start nach 3 Minuten.

---

## 29. Standby/Resume-Black screen nex: S3 `deep` -> `s2idle` (2026-12-19)

**Symptom:** Zwei Standby-Zyklen auf `nex` blieben beim Aufwachen schwarz
haengen, nur Reset half. Journal endet jeweils direkt nach
`PM: suspend entry (deep)` (keine `Freezing`-/`ACPI`-/`PM: suspend exit`-
Zeilen, kein Resume erreicht):

- 2026-12-18 06:22:13 (Boot `-3`, umbriel `lock-and-suspend` nach Idle/screen-off)
- 2026-12-19 05:39:14 (Boot `-1`, dito)

**Geprueft / ausgeschlossen:**
- GPU: NVIDIA RTX 3070 Mobile (`GA104M`, `01:00.0`) ist die einzige aktive
  GPU und treibt `eDP-1`; AMD-iGPU ist nicht im PCI (dGPU-only). Treiber
  `nvidia-open-dkms 620.85.02`, Kernel `7.3.9-arch1-1`, `nvidia_drm.modeset=Y`,
  `fbdev=Y`; `/sys/power/mem_sleep` = `s2idle [deep]`.
- NVIDIA-Suspend-Konfiguration ist vollstaendig: `nvidia-suspend/resume/
  hibernate.service` enabled, `NVreg_PreserveVideoMemoryAllocations=1`,
  `NVreg_TemporaryFilePath=/var/tmp`, `NVreg_DynamicPowerManagement=0x02`,
  `/etc/modprobe.d/nvidia.conf` sauber. `nvidia-resume`/`systemd-sleep`-
  Hook laufen bei Erfolgen wie erwartet; im selben Boot gab es 11 saubere
  Suspend/Resume-Zyklen auf demselben Kernel/Treiber.
- Keine `NVRM`-/Xid-/OOM-/ACPI-/Kernel-Warnungen in den Journaleintraegen,
  `/sys/fs/pstore` leer, kein Anhalt fuer thermische/Netzwerk-Ursache;
  `scx_bpfland`/CPU-Hotplug laeuft bei allen erfolgreichen Zyklen normal.
- Bekannte Treiber-/Wayland-Auffaelligkeiten auf 620.85.02: `umbriel`
  loggt bei jedem erfolgreichen Resume `connector eDP-1: Failed to disable
  CRTC 200` (wlroots `DRM FD paused/resumed` durch `chvt 63` in
  `nvidia-sleep.sh`, siehe NVIDIA/open-gpu-kernel-modules #1378); bislang
  nur Kompositor-Handoff, nicht der harte Kernel-Hang. Deep-S3-Haenger mit
  identischem Journal-Ende (`PM: suspend entry (deep)`) sind fuer
  NVIDIA-open/620 + dGPU-only bei #1361/#1470 dokumentiert.

**Fix (minimal, Grafikstack unangetastet):** Deep-S3 vermeiden und auf
`s2idle` umstellen:
- `hosts/nex/kernel-cmdline`: `mem_sleep_default=s2idle` ergaenzt
- live `/etc/default/grub` (`GRUB_CMDLINE_LINUX`) analog ergaenzt,
  `grub-mkconfig -o /boot/grub/grub.cfg` neu erzeugt
- fuer den laufenden Boot zusaetzlich `echo s2idle > /sys/power/mem_sleep`

Damit umgeht der Suspend-Pfad den S3-Deep-Device-/GPU-D3hot-Resume-Pfad,
der bei NVIDIA-open 620 intermittierend haengen bleibt; `nvidia-suspend/
resume/hibernate`, `PreserveVideoMemoryAllocations` und `chvt`-Mechanismus
bleiben unveraendert. Trade-off: etwas hoeherer Standby-Verbrauch als S3
deep. `s2idle` ist in `/sys/power/mem_sleep` verfuegbar; ob der naechste
echte Standby-Zyklus sauber durchlaeuft, ist live noch zu bestaetigen.
Falls spaeter ein schwarzer Bildschirm bei *lebendem* System auftritt
(SSH/Logs laufen weiter), waere der naechste gezielte Schritt nur das
Entfernen des `chvt 63`-VT-Wechsels aus den NVIDIA-Sleep-Units (#1378),
nicht an der Grafik-/Modulkonfiguration.

**Nachtrag 2026-12-20:** `s2idle` hebt auf diesem Legion nicht die Hardware
ab (Tastatur/Power-LED blieben dauerhaft an, kein echtes Standby); siehe
§31 – wieder auf `deep` (S3) umgestellt.

---

## 30. Falsche Uhrzeit in Proton-Spielen (PoE2 22:14 statt 23:14, 2026-12-19)

**Symptom:** PoE2 zeigte im Spiel bzw. in `Client.txt` 22:14 statt 23:14
(UTC statt Europe/Berlin). Systemzeit (`timedatectl` = Europe/Berlin/CET)
und Steam-Logs waren korrekt; nur Spiele unter Proton/Wine liefen 1 Stunde
hinterher.

**Ursache:** Globales `TZ=Europe/Berlin` in `/etc/environment` (aus den
NixOS-Host-Dateien uebernommen). Proton/Wine/Spiele kommen mit dem
IANA-Namen in dieser Umgebung nicht zuverlaessig klar und fallen auf UTC
zurueck (bekanntes Proton-/Wine-Thema u. a. PoE-Forum „In-game clock
displaying UTC“, NixOS/nixpkgs #338266). Auf NixOS war dafuer der Wrapper
`/usr/local/bin/steam` (`unset TZ`) gedacht; auf Arch existiert er zwar,
wird aber von Desktop-/Autostart-Dateien mit absolutem `Exec=/usr/bin/steam`
umgangen. `/etc/localtime` zeigt bereits auf `Europe/Berlin`; ein
zusaetzliches `TZ` ist redundant.

**Fix (systemweit, keine Pro-Spiel-Optionen):**
- `TZ=Europe/Berlin` aus `/etc/environment` entfernt (live + `hosts/nex`,
  `hosts/lion-pc`, `hosts/benny`); Systemzeitzone kommt aus
  `/etc/localtime` (`Europe/Berlin`).
- Die zuvor testweise gesetzte PoE2-Launch-Option
  `TZ=CET-1CEST,M3.5.0,M10.5.0/3` wieder aus `localconfig.vdf` entfernt.
- Der Steam-Wrapper `unset TZ` bleibt als Sicherheitsnetz, ist mit
  entferntem globalem `TZ` aber nicht mehr noetig.

**Wichtig:** Die laufende Sitzung (systemd-User-Manager, Umbriel, Shell)
hat `TZ` noch im Speicher; erst nach einmal Abmelden/Neustart starten alle
Prozesse ohne `TZ`. Danach gilt die richtige Zeit automatisch fuer Steam/
Proton, Wine, Heroic, Lutris, Faugus und alle anderen Anwendungen.
`/etc/environment` ohne `TZ` und Systemzeitzone Europe/Berlin verifiziert;
Wine-Test mit unset TZ liefert lokale Zeit. Echter Spieltest nach Neustart
noch offen.

---

## 31. Standby-Korrektur nex: zurueck auf `deep` + kein `screen-off` vor Suspend (2026-12-20)

**Befund:** `s2idle` lief technisch sauber (2 Suspend/Resume-Zyklen,
`success=2`, `fail=0`, 00:11→01:21 und 03:05→13:08, kein Freeze), aber
Tastaturbeleuchtung und Power-LED blieben dauerhaft an, die Power-LED
blinkte nicht. Auf diesem Legion ist `s2idle` nur Software-Suspend ohne
echtes S0ix/Hardware-Standby – kein Ersatz fuer S3.

**Korrektur:**
- `mem_sleep_default=deep` statt `s2idle` in `hosts/nex/kernel-cmdline`,
  live `/etc/default/grub` und per `grub-mkconfig` in `/boot/grub/grub.cfg`;
  live zusaetzlich `echo deep > /sys/power/mem_sleep` (`s2idle [deep]`).
- Gegen die frueheren Deep-S3-Haenger: Beide Fehlfaelle passierten nach
  Noctalia-Idle `screen-off` (DPMS off) vor `lock-and-suspend`. Fuer
  NVIDIA-open 620.85.02 sind S3-Haenger mit zuvor abgeschaltetem Display
  dokumentiert (open-gpu-kernel-modules #1637/#1361/#1568; Workaround
  „screen-off vor Suspend vermeiden“ dort 6/6 sauber). Daher
  `idle.behavior.screen-off.enabled=false` in `hosts/nex/home/.local/state/
  noctalia/settings.toml`; live per `noctalia msg config-set ... false` +
  `config-reload`. Umbriel registriert jetzt nur noch `lock` (600 s) und
  `lock-and-suspend` (900 s); das Display bleibt bis zum S3-Eintritt an,
  S3 schaltet Panel/Tastatur/Power-LED hardwaremaessig ab.

**Trade-off:** Der gesperrte Bildschirm bleibt bis zum Suspend sichtbar
(4 min laenger als vorher), dafuer echtes Deep-Standby. Verifiziert:
`/sys/power/mem_sleep` = `s2idle [deep]`, `grub.cfg` mit
`mem_sleep_default=deep`, Umbriel-Log ohne `screen-off`-Registrierung.
Naechster realer Standby-Zyklus bleibt zu beobachten.

---

## 32. Login-Schleife nach Update: `umbriel` gegen altes `libdisplay-info.so.3` gelinkt (2026-12-20)

**Symptom:** Nach `pacman -Syu`/Reboot am 2026-12-20 17:10 kam der
Noctalia-Greeter, Passwort wurde akzeptiert, Session startete und landete
sofort wieder im Greeter (Login-Schleife).

**Ursache:** Das Update hob `libdisplay-info` `0.3.0-1` -> `0.4.0-1`
(SONAME `libdisplay-info.so.3` -> `.so.4`) und `lib32-libdisplay-info`
analog an; `wlroots0.20 0.20.3-2` wurde dagegen neu gebaut, das
Chaotic-Paket `umbriel-git 1:1.1.0.r2022.c584df8-1` aber noch gegen
`.so.3`. Beim Session-Start:

```
/usr/bin/umbriel: error while loading shared libraries:
libdisplay-info.so.3: cannot open shared object file: No such file or directory
```

`umbriel.service` beendete sich mit Status 127, systemd stoppte die
Session, greetd zeigte wieder den Greeter (mehrfach im Journal).

**Fix:** `umbriel-git` aus dem AUR-PKGBUILD (`/tmp/umbriel-build`, Quelle
gleicher Commit `c584df8` = r2022) mit den aktuellen Bibliotheken neu
gebaut (`makepkg -s`, Build-Deps `meson ninja nlohmann-json pkgconf
wayland-protocols` nachinstalliert) und per `pacman -U` installiert.
Danach: `readelf`/`ldd` nur noch `libdisplay-info.so.4`, `umbriel --version`
= `1.1.0 (v1.1.0-49-gc584df834650)`, keine weiteren Binaries mit
`.so.3`-Referenz, `umbriel-git` reinstalliert (Version bleibt
`1:1.1.0.r2022.c584df8-1`). Greeter läuft wieder; Login moeglich.

**Hinweis:** Sobald Chaotic/Upstream `umbriel-git` neu baut oder eine neue
Revision liefert, normal aktualisieren. Bei erneutem SONAME-Sprung
(`libdisplay-info`) darauf achten, dass `umbriel-git` nachgezogen ist.

**Auch lion-pc (2026-12-20):** Das Update dort auf r2022/libdisplay-info 0.4.0 hatte denselben Bruch (`libdisplay-info.so.3` fehlte in `umbriel`, Login-Schleife nach Reboot drohte). Auf `nex` neu gebautes `umbriel-git 1:1.1.0.r2022.c584df8-1` (gegen `.so.4`) nach `/home/lion/` kopiert und per `fix-umbriel.sh` installiert; zusaetzlich `rebuild-detector 4.4.5-1` installiert. `ldd /usr/bin/umbriel` -> `libdisplay-info.so.4`, `umbriel --version` = `1.1.0 (v1.1.0-49-gc584df834650)`.

**Vorbeugung (2026-12-20):** `rebuild-detector 4.4.5-1` (offizielles Repo
`extra`, inkl. `checkrebuild` und libalpm-Hook `rebuild-detector.hook`)
installiert. Der Hook laeuft nach jedem `pacman`-Upgrade und meldet
Fremd-/AUR-Pakete, die gegen aktualisierte Bibliotheken neu gebaut werden
muessen; aktueller Testlauf `checkrebuild` = leer. Falls `umbriel-git`
dort auftaucht: `paru -S --rebuild umbriel-git` vor dem naechsten
Reboot. Soname-Spruenge sind selten; normale ABI-kompatible Updates
brechen `umbriel` nicht.

---

## 33. Sidekick unter XWayland: Umbriel verweigert X11-Desktop-Eingabe + Workspace-Keybind-Migration (2026-12-22)

**Symptom:** Sidekick (`Sidekick-linux-x64.AppImage`, v2026.12.8, XWayland-Client)
erkannte `Strg+D`, fokussierte PoE2 korrekt, kopierte aber nichts:
`[Clipboard] Nothing was copied after 543 ms`. Im Journal:

```
[xwayland ei] Unhandled event EI_EVENT_SYNC (91)
umbriel[1428]: [server] input permission requested id=1 app='Sidekick'
umbriel[1428]: [server] input permission denied id=1 app='Sidekick'
```

**Ursache:** Sidekick sendet simuliertes `Ctrl+C` per XTest/Xwayland-EI an
Umbriels native EIS-Schnittstelle. Umbriel verlangt dafuer eine Freigabe
(„Allow desktop control?“); ohne Bestaetigung wird sie nach ~25 s abgelehnt.
Der Prompt war im laufenden Betrieb nicht sichtbar/bestaetigbar.

**Fix (nex, live + Repo):** In `cfg/input.toml`:

```toml
[input]
x11_input_allow = true
```

Damit duerfen X11/XWayland-Apps synthetische Eingaben ohne Prompt senden.
**Sicherheits-Trade-off:** Jede X11-App desselben Users kann damit Maus und
Tastatur steuern; Umbriel kann nicht auf einzelne Apps einschraenken (Namen
sind selbst gemeldet). Deshalb nur auf `nex` gesetzt; `lion-pc`/`benny`
behalten den Default `false`. Verifiziert: `umbriel config validate` = ok,
`umbriel config get input.x11_input_allow` = `true`, Log
`config reloaded (sections: input)`.

**Live-Test Sidekick:** Damit der Hook unter nativem Wayland-PoE2 zuverlaessig
greift und die Wayland-Zwischenablage gelesen wird, Sidekick mit
`SIDEKICK_LINUX_INPUT=libinput XDG_CURRENT_DESKTOP=KDE` starten
(`HookSet=libinput`, `Clipboard=wl-clipboard`); ohne die Variablen nutzt er
`XRecord`/`xsel`. **xsel ist Pflicht:** Im XWayland-Modus (bzw. ohne
KDE-Spoof) waehlt Sidekick `Clipboard=xsel` und verlangt das Binary; es fehlte
auf `nex` und wurde am 2026-12-22 nachinstalliert (`extra/xsel 1.2.1-2`,
in `shared/packages.list` ergaenzt).

**Teststand 2026-12-22 Abend:** XWayland-PoE2 ist wieder aktiv; physisches
`Strg+C` funktioniert unter nativem Wayland einwandfrei (Item-Text kommt per
`wl-paste` an, laesst sich in Sidekick einfuegen und suchen). Sidekicks
simuliertes `Ctrl+C` ueber sein uinput-Virtual-Keyboard (`SIDEKICK_LINUX_INPUT=libinput`)
kommt bei nativem Wayland-PoE2 aber nicht an (`Nothing was copied after ~536 ms`),
waehrend Hotkey und `wl-clipboard` laufen. Kein passender Upstream-Issue bei
Sidekick fuer Nicht-KDE/wlroots gefunden; Sidekicks Wayland-Pfad ist KDE-zentrisch
(#1376). XWayland-VRR: Umbriel meldet `Adaptive sync: enabled` und
`direct scanout active`, liefert aber beim Bewegen matschige Schrift; natives
Wayland ist scharf. Offen, ob Sidekick im XWayland-Modus mit `xsel` jetzt
automatisch kopiert (Sidekick nach xsel-Installation neu starten).

**Zusaetzlich beim Config-Abgleich (Upstream `6290de3d`, 165 Commits seit
`7964e21`) gefunden:** `workspace-switch 1` u. a. bedeuten inzwischen einen
*Workspace-Namen*; unsere statischen Workspaces (`workspaces = 4`) sind
unbenannte Positionen (`"named": false`), daher liefen alle numerischen
Workspace-Bindings ins Leere. In `cfg/keybinds.toml` auf allen Hosts (plus
live auf nex) umgestellt:

- `workspace-switch 1..9` -> `workspace-switch --index 1..9`
- `window-move-to-workspace 1..9` -> `... --index 1..9`
- `window-move-to-workspace-silent 1..9` -> `... --index 1..9`

Alle drei Host-Configs `config: ok`, live per `umbriel msg config-reload`
geladen. `umbriel.md` auf Stand `2026-12-22` fortgeschrieben und
`noctalia.toml` (nex) mit dem Live-Template abgeglichen. Offener Punkt:
NixOS-Configs ebenfalls auf `--index` umstellen.

---

## 34. lion-pc DNS: Umstellung von AdGuard DNS auf Control D `Kids Profile` (2026-12-23)

**Anlass:** AdGuard DNS fiel mehrfach stundenlang aus (FRITZ!Box-Log:
19.12. 15:16–17:27, 21.12. 18:58–22.12. 04:19, 23.12. 01:14–04:43; jeweils
ohne WAN-Drop; lion-pc mit direktem IPv6-DoT gleichzeitig betroffen).
AdGuard-Statusseite meldete nichts; zusaetzlich ist die DoT-Implementierung
der FRITZ!Box bekannt instabil. Für lion-pc (Jugendschutz) daher Umstieg auf
Control D `Some Control` (30-Tage-Test ohne Karte, danach monatlich 3 $,
keine Jahresbindung) mit Profil `Kids Profile` und Endpoint `Lion`.

**Repo-Config (`hosts/lion-pc/config/etc/systemd/resolved.conf.d/50-lion.conf`):**
```ini
[Resolve]
DNS=76.76.2.22#1jtd7c1drx4.dns.controld.com 2606:1a40::22#1jtd7c1drx4.dns.controld.com
DNSOverTLS=yes
Domains=~.
MulticastDNS=resolve
LLMNR=no
DNSSEC=no
```
Die Bootstrap-IPs `76.76.2.22` / `2606:1a40::22` gehoeren zu
`dns.controld.com`; DoT-Hostname ist `<Resolver-ID>.dns.controld.com`.
**Achtung:** Die Resolver-ID beginnt mit der Ziffer `1` (nicht Kleinbuchstabe
`l`); falsche Lesart ergab `REFUSED` bei allen Anfragen.

**Endpoint-Test 2026-12-23 (DoH + DoT, korrekte ID):**
- Erlaubt: `example.com`, Discord (`discord.com`, `discord.gg`,
  `discordapp.com`, `discord.media`), WhatsApp, Roblox, Spotify, Netflix,
  YouTube (via `restrict.youtube.com`), Google (via
  `forcesafesearch.google.com`), Steam inkl. Store/API/CDN
  (`cdn.steamstatic.com`, `steamcdn-a.akamaihd.net`,
  `cache1-fra1.steamcontent.com`).
- Blockiert (`0.0.0.0`): Adult (`pornhub.com`, `xvideos.com`), Gambling
  (`betway.com`), Social (`reddit.com`, `instagram.com`, `tiktok.com`,
  `telegram.org`, `twitch.tv`, `facebook.com`, `twitter.com`, `x.com`).
- Discord/WhatsApp bleiben trotz Social-Filter erreichbar; einzelne Dienste
  koennen bei Bedarf per Service-Bypass freigegeben werden.
- `Authorize by Secure DNS` fuer den Endpoint aktiviert (IP-Lernen); DoT/DoH
  brauchen keine manuelle IP-Freigabe. `Require Authorized IPs` aus lassen.

**Status (live seit 2026-12-23):** Auf lion-pc `sudo arch-apply` +
`systemctl restart systemd-resolved` ausgefuehrt; Backup
`/var/backups/arch-config/2026-12-23_094050.tar.gz`. `resolvectl status`:
Globaler DNS-Server `76.76.2.22#1jtd7c1drx4.dns.controld.com` (+ IPv6),
`+DNSOverTLS`; NetworkManager `ipv4.ignore-auto-dns`/`ipv6.ignore-auto-dns`
= `yes`. Testqueries auf lion-pc: `discord.com` und
`store.steampowered.com` loesen normal auf; `pornhub.com`/`betway.com` ->
`0.0.0.0`/`::`; `www.google.com` -> `forcesafesearch.google.com`;
`www.youtube.com` -> `restrict.youtube.com`. FRITZ!Box hat ihr eigenes
Control-D-Endpoint/Profil; lion-pc nutzt seinen Endpoint direkt (DoT).
