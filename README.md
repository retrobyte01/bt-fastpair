# Bluetooth Fast Pair (Beta)

> **Beta / Early Idea Disclaimer:** This plugin is a **beta prototype** and a rough idea I built to test out an Android Fast Pair-style Bluetooth audio popup inside Omarchy. If people find it useful, I'll keep polishing it — **if you think this is a waste of time, redundant, or not worth having, please leave an honest comment** (negative feedback is genuinely helpful, and I'm happy to delete/archive it if that's the consensus).

![Bluetooth Fast Pair preview](preview.png)

An **Omarchy shell bar-widget plugin** (`dih.bt-fastpair`) that adds an Android Fast Pair-style bottom sheet popup for Bluetooth audio devices (earbuds/AirPods, headphones, headsets, speakers) plus a compact bar quick-manager.

## Features (Beta)

- **Floating Android Fast Pair-style bottom sheet** (`OverlayWindow`):
  - Automatically pops up when a Bluetooth audio device **connects** (shows real BlueZ battery % when reported, e.g. `Battery 70%`).
  - Pops up for **saved (paired, not connected)** and **nearby unpaired** audio devices that advertise while scanning (via event-driven `gdbus monitor` on `org.bluez`).
  - **Decline vs. Skip:** top-right `×` temporarily skips (2-minute cooldown); **`Decline`** permanently ignores an unpaired device (stored locally in `~/.local/state/omarchy/bt-fastpair-declined.json`) with a **`Reset declined (N)`** pill in the popup to undo.
  - Inset auto-dismiss progress bar that pauses on hover.
- **Audio-only filtering:** hides phones, mice, keyboards, watches, gamepads, and random beacons — only shows audio devices (earbuds/AirPods, headphones/headsets, speakers, `audio-*` icons).
- **Low-power `Auto: On` scanning (enabled by default):**
  - Runs brief `5s` discovery bursts with `60s` rest intervals (~92% radio idle).
  - Automatically **pauses** (`Auto: Paused`) whenever an external/Bluetooth/USB audio sink is connected, and resumes when it disconnects.
  - Toggleable anytime from the popup footer.
- **AirPods-style top bar icon:** shows an earbuds outline when idle (`󱡒`), earbuds-off when Bluetooth is disabled (`󱡑`), and the connected device's glyph when connected.
- **Theme, i18n, and safety:** follows live Omarchy colors/fonts/animations, keeps strings in `i18n/en.json`, renders dynamic text with `Text.PlainText`, validates saved MAC addresses, and invokes `omarchy-bluetooth` with array arguments.

## Known Limitations

- **Bluetooth cannot tell if an unconnected device is already connected to another phone/laptop:** BlueZ (`org.bluez.Device1`) does not expose that state. The plugin skips `blocked` and `connectable: false` devices when BlueZ reports them, and multipoint earbuds that still advertise while connected to a phone may still appear.
- **Battery %** only displays if the connected Bluetooth device reports it to BlueZ (`batteryAvailable`).
- Still early beta — please comment honestly on bugs, battery impact, or whether this belongs in the marketplace at all.

## Dependencies

- Omarchy shell (`omarchy-shell` / Quickshell with `Quickshell.Bluetooth`, `Quickshell.Services.Pipewire`, `Quickshell.Io`, `Quickshell.Wayland`)
- `omarchy-bluetooth` (included with Omarchy, used for connect/disconnect/pair actions)
- `gdbus` (GLib, usually pre-installed) — used only during active scan windows to detect RSSI/advertising signals from paired-but-disconnected audio devices

Does **not** modify any existing user configuration files on its own (only reads/writes its own declined-list file at `~/.local/state/omarchy/bt-fastpair-declined.json`).

## Installation

```bash
git clone https://github.com/retrobyte01/bt-fastpair.git ~/.config/omarchy/plugins/dih.bt-fastpair
omarchy plugin validate ~/.config/omarchy/plugins/dih.bt-fastpair
omarchy bar put dih.bt-fastpair --section right
omarchy restart shell
```

## Controls & IPC

- **Left-click bar icon:** open/close quick sheet (`Scan`, `On`/`Off`, `Auto: On`/`Off`, `Reset declined`, `Preview`)
- **Right-click bar icon:** preview the Fast Pair bottom sheet
- **IPC:**
  ```bash
  omarchy-shell dih.bt-fastpair preview
  omarchy-shell dih.bt-fastpair previewNearby
  omarchy-shell dih.bt-fastpair dismiss
  omarchy-shell dih.bt-fastpair toggle
  omarchy-shell dih.bt-fastpair toggleAutoScan
  ```

## Removal

```bash
omarchy plugin disable dih.bt-fastpair
rm -rf ~/.config/omarchy/plugins/dih.bt-fastpair
rm -f ~/.local/state/omarchy/bt-fastpair-declined.json
omarchy restart shell
```

## Feedback

Please open an issue or comment honestly on whether this plugin feels useful or unnecessary. If people think it's redundant with the built-in Bluetooth panel or a waste of time, I'll happily remove it.

## License

[MIT](LICENSE)
