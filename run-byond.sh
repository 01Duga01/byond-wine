#!/bin/sh
# Лаунчер BYOND. Лежит в корне префикса, префикс берём по своему расположению.
WINEPREFIX="${WINEPREFIX:-$(cd "$(dirname "$0")" && pwd)}"
WINE="${WINE:-wine}"
FIX="$WINEPREFIX/drive_c/byond-fix"
export WINEPREFIX
export WINEDEBUG="${WINEDEBUG:--all}"
# пока не пойман виновник 800x600
export DXVK_LOG_LEVEL=info
export DXVK_LOG_PATH='C:\byond-fix\logs'
cd "$WINEPREFIX/drive_c/Program Files (x86)/BYOND/bin" || exit 1

# без conf (старые установки) порт отладки всегда был включён
CHAT_CLEANER=1
[ -f "$WINEPREFIX/byond-wine.conf" ] &&
    CHAT_CLEANER=$(sed -n 's/^CHAT_CLEANER=\([01]\)$/\1/p' "$WINEPREFIX/byond-wine.conf")

"$WINE" 'C:\byond-fix\noflicker.exe' >/dev/null 2>&1 &
python3 -I "$FIX/reconnect-guard.py" >/dev/null 2>&1 &
if [ "$CHAT_CLEANER" = 1 ]; then
    python3 -I "$FIX/chat-cleaner.py" >/dev/null 2>&1 &
fi

# Hyprland: полоску трея Wine (explorer.exe без заголовка) этого префикса
# убираем в special:byondtray
tray_windows() {
    hyprctl clients -j | python3 -I -c '
import json, sys, os
prefix = os.path.realpath(os.environ["WINEPREFIX"])
for c in json.load(sys.stdin):
    if c["class"] != "explorer.exe" or c["title"]:
        continue
    try:
        env = open("/proc/%d/environ" % c["pid"], "rb").read().split(b"\0")
    except OSError:
        continue
    if any(e.startswith(b"WINEPREFIX=") and os.path.realpath(e[11:].decode()) == prefix for e in env):
        print("hidden" if c["workspace"]["name"] == "special:byondtray" else c["address"])
'
}

hide_tray() {
    [ -n "$HYPRLAND_INSTANCE_SIGNATURE" ] && command -v hyprctl >/dev/null || return
    for i in $(seq 1 50); do
        addrs=$(tray_windows)
        [ "$addrs" = hidden ] && return
        addrs=$(printf "%s\n" $addrs | grep -v '^hidden$')
        if [ -n "$addrs" ]; then
            for a in $addrs; do
                # Lua-конфиг, иначе старый синтаксис
                [ "$(hyprctl dispatch "hl.dsp.window.move({ workspace = \"special:byondtray\", follow = false, window = \"address:$a\" })" 2>/dev/null)" = ok ] ||
                    hyprctl dispatch movetoworkspacesilent "special:byondtray,address:$a" >/dev/null 2>&1
            done
            return
        fi
        sleep 0.2
    done
}

# WebView2 обновляется сам, так что проверяем msedge.dll на каждом запуске.
# Пока он запущен, файл трогать нельзя.
align_webview() {
    pgrep -f 'msedgewebview2\.exe' >/dev/null && return
    for dll in "$WINEPREFIX"/drive_c/Program\ Files\ \(x86\)/Microsoft/EdgeWebView/Application/*/msedge.dll; do
        [ -f "$dll" ] || continue
        python3 -I "$FIX/pealign.py" --check "$dll" && continue
        python3 -I "$FIX/pealign.py" "$dll" "$dll.aligned" >/dev/null &&
            mv -f "$dll" "$dll.orig" && mv -f "$dll.aligned" "$dll"
    done
}
align_webview

if [ -n "$1" ]; then
    "$WINE" byond.exe "$@"
    hide_tray
    exit
fi

if pgrep -f 'BYOND\\bin\\byond.exe' >/dev/null; then
    "$WINE" byond.exe
    hide_tray
    exit
fi

# byond.exe стартует в трей, второй вызов показывает окно
"$WINE" byond.exe &
if "$WINE" 'C:\byond-fix\waitwin.exe' 30; then
    for i in 1 2 3; do
        "$WINE" byond.exe
        "$WINE" 'C:\byond-fix\waitwin.exe' --visible 2 && break
    done
fi
hide_tray
wait
