# byond-wine

[Русский](README.md)

Fixes for running BYOND 516 (Space Station 13) under Wine on Linux. Installs
BYOND into a separate prefix and configures it.

Tested with Wine 11.22, BYOND 516.1689, WebView2 158.

Root causes and details of each fix (in Russian): [NOTES.md](NOTES.md).

## Requirements

wine, winetricks, cabextract, curl, python3, iproute2 (`ss`), winegcc (ships with
Wine), a Vulkan driver.

## Installation

```sh
git clone https://github.com/01Duga01/byond-wine && cd byond-wine
./install.sh
```

The default prefix is `~/Games/byond`, set `WINEPREFIX` to change it. The BYOND
installer has to be clicked through manually; keep the default path. Re-running
`install.sh` is safe.

WebView2 (Evergreen Standalone Installer x64) is downloaded from Microsoft and
installed automatically if the prefix doesn't have it. BYOND must be closed
during installation.

Variables:

| Variable | Default | |
|---|---|---|
| `WINEPREFIX` | `~/Games/byond` | |
| `BYOND_VERSION` | `516.1689` | |
| `BYOND_INSTALLER` | | path to an already downloaded BYOND installer |
| `WEBVIEW2_INSTALLER` | | path to an already downloaded WebView2 installer |
| `NO_DESKTOP=1` | | don't create `~/.local/bin/byond` and the .desktop file |
| `CHAT_CLEANER` | `0` | chat cleaner, see below |
| `LAYOUT_FIX` | `0` | keyboard layout workaround, see below |

If `CHAT_CLEANER` or `LAYOUT_FIX` is unset, the installer asks.

Run with `byond`, the menu entry, or a `byond://host:port` link.

## What it fixes

- Lighting (stripes, white tiles): native d3dx9 and d3dcompiler, DXVK.
- WebView2 memory usage: `--renderer-process-limit=2` via registry policy, and
  page-aligning `msedge.dll` sections (`src/pealign.py`) so Wine maps them from
  the file instead of copying them into every process. Roughly 14 GB down to 4 GB.
- Map flickering over HTML windows: `noflicker.exe` clears `WS_EX_TRANSPARENT`
  on browser containers.
- Cyrillic in maptext: native `usp10.dll` from Windows XP SP3 for dreamseeker.exe.
  Wine's usp10 returns character codes instead of glyph indices for bitmap fonts.
- Fonts: bitmap `Small Fonts` 4/5/6pt and `MS Serif` 5/6pt in cp1251, built from
  X11 misc-fixed (`fonts/`).
- Client hanging after a server restart, empty tgui-say input window:
  `reconnect-guard.py` restarts the client.
- 800x600 display mode: `noflicker.exe` restores the native mode and logs to
  `C:\byond-fix\modechange.log`.

`usp10.dll` is not included; `install.sh` downloads the XP SP3 package from
Microsoft and verifies its checksum.

## Chat cleaner

`chat-cleaner.py` keeps the last 100 chat messages, every 30 minutes. It needs
the WebView2 debug port on `127.0.0.1:9222`, which gives any local process access
to the game windows. Disabled by default.

## Keyboard layout

Wine (winex11) translates keys using the first XKB layout instead of the active
one, so BYOND gets Latin input on non-Latin layouts. Workaround: keep the active
layout first.

- KDE, GNOME: [desktop/](desktop/)
- Hyprland: [hyprland/](hyprland/)

Enabled with `LAYOUT_FIX=1`.

## Known issues

- The root cause of the post-restart hang and the lost tgui-say page is unknown.
  Every reconnect shows BYOND's 15 second non-member splash.
- The root cause of the display mode change is unknown, DXVK is suspected.
- Wine's Wayland driver is not supported: WebView2 windows are not shown.
- The KDE and GNOME layout workaround has not been tested in a real session.
- `reconnect-guard.py` has only been tested on Hyprland. Its window title and
  tgui-say rules (windows are read over X11) have not been tested on KDE or GNOME.

## Logs

`$WINEPREFIX/drive_c/byond-fix/logs/` and `$WINEPREFIX/drive_c/byond-fix/modechange.log`.
The launcher silences Wine output; for debugging: `WINEDEBUG= ~/Games/byond/run-byond.sh`.

## License

MIT. misc-fixed fonts: public domain.
