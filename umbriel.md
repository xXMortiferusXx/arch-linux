# Umbriel – Arch-Tracking

Zweck: Version, Config-Stand und Upstream-Änderungen für den **Arch-Port**
(`xXMortiferusXx/arch-linux`) nachvollziehbar halten.

> Die NixOS-Version liegt separat unter `xXMortiferusXx/nix-config/umbriel.md`.
> Dort steht der **NixOS-Pin**; hier steht der **Arch-Stand**. Nicht vermischen.

## Stand 2026-12-22

| | |
|---|---|
| Arch-Paket | `umbriel-git 1:1.1.0.r2043.6290de3-1` (chaotic-aur) |
| Binary | `umbriel 1.1.0 (v1.1.0-70-g6290de3d7139)` |
| Portal | `xdg-desktop-portal-umbriel-git 1.1.0.r115.7a6ff1c-1`, Frontend `xdg-desktop-portal 1.22.2-1` |
| Noctalia | `noctalia-git 1:5.8.0.r6684.g454e206eb-1` |
| Upstream `main` | `6290de3d` |
| Config-Validierung | `umbriel config validate` → `config: ok` (nex, lion-pc, benny) |
| Shader-Effekte | deaktiviert (Versuch 2026-11-24 verworfen) |
| NixOS-Pin | zuletzt geprüft 2026-12-02: `3bb6616` (nix-config) |

Unser Arch-Binary entspricht **Upstream `main`** (`6290de3d`, 2043 Commits,
0 Commits dahinter). Gegenüber dem letzten Stand in dieser Datei
(`7964e21`, 2026-12-06) sind **165 Commits** hinzugekommen; `chaotic-aur`
hat `umbriel-git` inzwischen auf `r2043` neu gebaut.

## Neu im Upstream seit `7964e21` (bis `6290de3d`, 2026-12-22)

- **Screenshots/Capture nativ**: eigene Screenshot-Engine (`[screenshot]`),
  Actions `screenshot-output`, `screenshot-region`, `screenshot-all`,
  `screenshot-window`, `screenshot-output <output>`; optionales
  `confirm_region`, Einfrieren, Zwischenablage/Speichern; Screen-Capture-v1-
  Protokoll und Output-Region-Capture. Wir nutzen weiter Noctalia für
  Screenshots, deshalb keine Umstellung nötig.
- **Workspaces**: globale benannte Workspaces + `--pull`, `--create`,
  `workspace-return-home`, `[workspaces] back_and_forth`/`skip_empty`/
  `cross_output_switch`. **Wichtig:** ein nacktes `workspace-switch 1` ist
  jetzt ein *Name*; Positionen auf dem aktuellen Output gehen nur noch über
  `--index 1` (siehe Config-Änderungen unten).
- **Input/Xwayland**: `[input] x11_input_allow` (XTest-Anfragen von
  X11/XWayland-Apps über Umbriels native EIS; ohne `true` fragt Umbriel per
  „Allow desktop control?“), `tiled_edge_resize`, `hover_raise_delay_ms`;
  Xwayland-Fixes (u. a. windowed fullscreen, `_NET_WM_ICON`,
  Fixed-Size-Tools am Parent, NoInput-Fokus).
- **Outputs/Rendering**: Anzeige-Vorschau mit Auto-Rollback über
  `--overrides`, ICC-LUT/vcgt, `appearance.corner_shape` (smooth/circular),
  geteilte Shell-Schatten/Material-Protokoll, Screen-Zoom per Mausrad;
  Session-Lock meldet sich automatisch bei logind.
- **Config/IPC**: `--overrides <file>`, `"unbind"`-Tombstone, Global-
  Shortcut-Freigaben werden zwischen Sessions geteilt, Security-Context-
  Regeln, `appearance.tab_bar.attach`/`title_format`.
- **Overview/Scratchpad/Animation**: Live-Vorschau + gecachte App-Icons,
  Workspace-Strip, Scratchpad `capture_launches`, diversere Layout-/Fokus-/
  Render-Fixes.

## Config-Änderungen 2026-12-22

1. **`cfg/input.toml` (nex, live + Repo): `[input] x11_input_allow = true`**
   - Grund: Sidekick (XWayland-Client) sendet simuliertes `Ctrl+C` über
     Xwayland/libei an Umbriels EIS-Backend. Ohne Freigabe erschien
     „Allow desktop control?“ (bzw. wurde nach ~25 s abgelehnt) →
     `[Clipboard] Nothing was copied`.
   - Sicherheit: `true` erlaubt **jeder** X11-App desselben Users, Maus und
     Tastatur ohne Rückfrage zu steuern; X11-Apps melden ihren Namen selbst,
     Umbriel kann nicht auf Steam/Sidekick einschränken. Deshalb nur auf
     **nex** gesetzt; `lion-pc`/`benny` bleiben beim Default `false`.
   - Verifiziert: `umbriel config validate` = ok, `umbriel config get
     input.x11_input_allow` = `true`, Log `config reloaded (sections: input)`.
2. **`cfg/keybinds.toml` (nex live + nex/lion-pc/benny): Workspace-Actions
   auf `--index N` umgestellt**
   - `workspace-switch 1..9` → `workspace-switch --index 1..9`
   - `window-move-to-workspace 1..9` → `... --index 1..9`
   - `window-move-to-workspace-silent 1..9` → `... --index 1..9`
   - Grund: Seit den globalen Workspaces ist eine nackte Zahl ein
     Workspace-Name; unsere statischen Workspaces (`workspaces = 4`) sind
     unbenannte Positionen (`"named": false`) → alte Bindings liefen in
     `unknown workspace: N`. Alle drei Hosts validiert, live per
     `umbriel msg config-reload` geladen.
   - **NixOS-Configs** müssen bei Gelegenheit genauso auf `--index`
     umgestellt werden.
3. **`hosts/nex/home/.config/umbriel/noctalia.toml`** mit dem aktuellen
   Noctalia-Template abgeglichen (neue Accent-/Border-/Scratchpad-Farben;
   wird von Noctalia erzeugt, nicht manuell pflegen).

## Config-Pfade

- Repo: `hosts/nex/home/.config/umbriel/` und `hosts/lion-pc/home/.config/umbriel/`
  (sowie `hosts/benny/home/.config/umbriel/`)
- Live: `~/.config/umbriel/` (`config.toml`, `cfg/*.toml`, `noctalia.toml`)
- `noctalia.toml` wird von Noctalia erzeugt (Farben/Templates).
- `/usr/local/bin/start-umbriel` ist der leise Login-Wrapper
  (`stdout/stderr` → `/dev/null`); das Paket-Skript liegt unter
  `/usr/bin/start-umbriel`.

## Verhältnis zu NixOS

Die `cfg/*.toml` waren aus den NixOS-Configs übernommen
(`home/mortiferus/config/umbriel`, `home/lion/config/umbriel`). Bewusste
Arch-Unterschiede (Stand 2026-12-22):

| Datei | Arch | NixOS |
|---|---|---|
| `config.toml` | `general.autostart = ["noctalia"]` | leer; Autostart über systemd-user |
| `display.toml` (nex) | eDP-1 = amdgpu/aktiv, eDP-2 = nvidia/Rollback | Kommentare/Blöcke vertauscht (nur Doku) |
| `noctalia.toml` | von Noctalia erzeugt | nicht im NixOS-Config-Repo |
| `start-umbriel` | leiser Wrapper in `/usr/local/bin` | Home-Manager/systemd-Service |
| `cfg/keybinds.toml` | Workspace-Bindings mit `--index` (alle Hosts) | noch auf `--index` umstellen |
| `cfg/input.toml` (nex) | `x11_input_allow = true` für Sidekick | offenbar nicht nötig / nicht gesetzt |

## Feature-Entscheidung (aktueller Stand)

| Feature | Empfehlung |
|---|---|
| `input.x11_input_allow = true` | **Nur nex** (Sidekick/XWayland); Sicherheits-Trade-off bewusst akzeptiert |
| `[input] tiled_edge_resize` | Default `false`; nicht nötig |
| `[input.focus] hover_raise_delay_ms` | Irrelevant bei `follows_mouse = "off"` |
| `[workspaces] back_and_forth` | Bereits in `cfg/layout.toml` gesetzt |
| `[workspaces] skip_empty` | Optional, aktuell Default `false` (alle 4 Workspaces sichtbar) |
| Native `[screenshot]` / Screenshot-Actions | Nicht umgestellt; Noctalia macht Screenshots weiter |
| `--overrides` / `"unbind"` | Verfügbar; aktuell nicht genutzt |
| `appearance.corner_shape`, `tab_bar.attach`/`title_format` | Defaults (smooth, none, `{title}`) passen |
| Geteilte Shell-Schatten | `[appearance.shadow]` ist bereits aktiv (`enabled = true`) |
| Session-Lock/logind, Global-Shortcut-Sharing | Automatisch, keine Config-Änderung |
| `[effects]` (pulse/glow) | **Verworfen**: iGPU-Last zu hoch, bleibt deaktiviert |
| Scratchpad Show/Hide/Pin/Stay-up | Optional; wir nutzen bereits `Mod+Tab` + `scratchpad-window-show-*` |
| `spawn-floating` | Optional; aktuell nicht gebunden |

## Effekte: `appearance` vs. `[effects]`

- **`appearance`** (aktiv): `blur`, `shadow`, `corner_radius = 12`,
  `drag_opacity`, `animation` (popin/fade/snappy). Das ist der normale
  „moderne“ Look und läuft bereits.
- **`[effects]`** (deaktiviert): separate GLSL-Engine. Ein Versuch mit
  `pulse-bright` (Border) und `glow-subtle` (Cursor) am 2026-11-24 wurde
  **verworfen**: Mit `max_fps=0` (165-Hz-Panel) ging die AMD-iGPU auf ~65 %;
  selbst mit `max_fps=30` blieb sie mit beiden Effekten bei ~24 %. Für den
  kleinen visuellen Nutzen war das zu teuer. Live und im Repo wieder entfernt;
  `umbriel effects` zeigt keine Presets, `effects.border/cursor` sind leer.

Mitgelieferte Presets (nur nach Include + Selektor aktiv):

| Kind | Presets |
|---|---|
| Border | `pulse` (Palette + Light), `audio` (Spektrum) |
| Cursor | `glow`, `trail`, `trail-path` |
| Screen | `vignette` |
| Window | `scanlines` |
| Animation | `reveal`, `squash`, `workspace_wipe` |

**Fazit:** aus lassen. `border_effect_unfocused` ist nur innerhalb dieser
Engine relevant und ohne Border-Effekt wirkungslos. Wenn die Effekte später
noch einmal getestet werden, vorher die iGPU-Last mit
`/sys/class/drm/card1/device/gpu_busy_percent` messen und `max_fps` klein
halten.

## Check-Ablauf (für die Zukunft)

```bash
# 1) Installiertes Binary und Config (live + alle Host-Configs)
umbriel --version
umbriel config validate
for h in nex lion-pc benny; do
  umbriel config validate -c ~/Development/arch-linux/hosts/$h/home/.config/umbriel/config.toml
done

# 2) Upstream-Ref (main; cachix ist NixOS-only und hier irrelevant)
git ls-remote https://github.com/noctalia-dev/umbriel.git refs/heads/main

# 3) Commits seit dem letzten Stand
curl -fsSL "https://api.github.com/repos/noctalia-dev/umbriel/compare/<ALT>...<NEU>" \
  | jq -r '.ahead_by, (.commits[]? | .sha[0:7] + " " + (.commit.message | split("\n")[0]))'

# 4) Schema/Config prüfen (neue Keys, geänderte Semantik)
umbriel config schema --json > /tmp/umbriel-schema.json
umbriel config validate --json
umbriel config dump | jq '.effective // .'

# 5) NixOS-Configs vergleichen
#    (nix-config: home/mortiferus/config/umbriel, home/lion/config/umbriel)
```

Update: `paru -Syu` bzw. `pacman -Syu` zieht `umbriel-git`; danach
**Login-Neustart**, damit der laufende Compositor das neue Binary nutzt.
Anschließend beide Hosts validieren und diese Datei fortschreiben.

## Historie

- **2026-12-22**: Update auf `1.1.0.r2043.6290de3` (= Upstream `main`,
  165 Commits seit `7964e21`). Config-Abgleich: `x11_input_allow = true`
  nur auf nex für Sidekick/XWayland; Workspace-Keybinds auf allen Hosts von
  nackten Zahlen auf `--index` migriert (alter Syntax bedeutete inzwischen
  Workspace-Namen); `noctalia.toml` (nex) mit Live-Template abgeglichen;
  alle Host-Configs `config: ok`. Details oben und in `docs/arch-fix.md` §33.
- **2026-12-06**: Check; installiert `7964e21`, upstream `main` `2ef6eb88`
  (4 Commits). Neu: Layout-Fix, Shortcut-Editor (Portal), Animation für
  Floating-Minimize/Restore. `config: ok`; keine Config-Änderung nötig.
  `chaotic-aur` noch nicht rebuildet.
- **2026-12-02**: Arch `a01c6b6` = Upstream-HEAD (r1755); NixOS-Lock `3bb6616`
  (102 Commits zurück). `config: ok`, keine Migration. Neu: `refocus_raises`,
  `highest_refresh`/`highest_resolution`, `match.is_maximized`/Fullscreen,
  Resize-Crossfade, FX-Performance. Nichts davon erforderte Config-Änderungen.
- **2026-11-24 (Effekt-Versuch, verworfen)**: `pulse-bright` + `glow-subtle`
  getestet; der Cursor-Halo trieb die iGPU bei 165 Hz auf ~65 %, mit
  `max_fps=30` blieben ~24 %. Wegen unverhältnismäßiger Last live und im Repo
  deaktiviert; `effects` ist wieder leer, iGPU ~7–8 %.
- **2026-11-24**: Arch `a909081` = Upstream `main`/`cachix`; NixOS-Pin
  `2572005` (91 Commits zurück). `config: ok`; keine Migration. Neue Features:
  Global Shortcuts, Scratchpad-Verbesserungen, `spawn-floating`,
  `border_effect_unfocused`, Config-Diagnostik.
- **2026-11-24 (QEMU)**: Lion-Erstboot mit `a909081`; Greeter läuft,
  `umbriel config validate` = `config: ok`; grafischer Login headless nicht
  durchgeklickt.
- **2026-11-15**: NixOS-Pin `2572005`; `follows_mouse` auf `"off"` migriert;
  Config gültig.
