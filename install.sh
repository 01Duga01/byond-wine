#!/bin/sh
# Ставит BYOND в отдельный префикс со всеми фиксами. Можно запускать повторно.
#
#   WINEPREFIX       ~/Games/byond
#   WINE             wine
#   BYOND_VERSION    516.1689
#   BYOND_INSTALLER  уже скачанный установщик
#   WEBVIEW2_INSTALLER  уже скачанный MicrosoftEdgeWebView2RuntimeInstallerX64.exe
#   NO_DESKTOP=1     без ~/.local/bin/byond и .desktop
#   CHAT_CLEANER=1|0 чистка чата (открывает порт отладки WebView2 на 127.0.0.1:9222)
#   LAYOUT_FIX=1|0   обход русского ввода (KDE, GNOME, Hyprland)
# CHAT_CLEANER и LAYOUT_FIX спрашиваются, если не заданы. Без терминала берётся прошлый
# выбор или "нет".
set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"
export WINEPREFIX="${WINEPREFIX:-$HOME/Games/byond}"
export WINEARCH=win64
export WINEDEBUG=-all
WINE="${WINE:-wine}"
# wineserver из той же сборки, что и wine
WINESERVER="${WINESERVER:-$(dirname "$(command -v "$WINE" || echo /usr/bin/wine)")/wineserver}"
[ -x "$WINESERVER" ] || WINESERVER=wineserver
BYOND_VERSION="${BYOND_VERSION:-516.1689}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/winetricks"
CONF="$WINEPREFIX/byond-wine.conf"
FIX="$WINEPREFIX/drive_c/byond-fix"

# Evergreen Standalone Installer x64
WV2_URL='https://go.microsoft.com/fwlink/?linkid=2124701'
WV2_DIR="$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application"

# тот же файл, что качает winetricks winxpsp3, кэш общий
XPSP3_URL=http://www.download.windowsupdate.com/msdownload/update/software/dflt/2008/04/windowsxp-kb936929-sp3-x86-enu_c81472f7eeea2eca421e116cd4c03e2300ebfde4.exe
XPSP3_SHA=62e524a552db9f6fd22d469010ea4d7e28ee06fa615a1c34362129f808916654
XPSP3_FILE="$CACHE/winxpsp3/WindowsXP-KB936929-SP3-x86-ENU.exe"
USP10_SHA=41a703e314eb8e397586b585c93f6e8243eccd44297c240a15c82d01516c35eb

AUTOSTART="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/byond-layout-first.desktop"
LF_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/byond-wine"
HYPR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
HYPR_SCRIPT="$HYPR/scripts/layout-first.py"
if [ -f "$HYPR/hyprland.lua" ]; then HYPR_CONF="$HYPR/hyprland.lua"; else HYPR_CONF="$HYPR/hyprland.conf"; fi
MARK='byond-wine: layout-first'

say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mВнимание:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31mОшибка:\033[0m %s\n' "$*" >&2; exit 1; }

reg() { "$WINE" reg add "$@" /f >/dev/null; }
# wineserver -w тут не подходит: после установки WebView2 в префиксе всегда висит
# MicrosoftEdgeUpdate.exe, и ожидание не кончается никогда
settle() { "$WINESERVER" -k 2>/dev/null || true; }
reg3264() { reg "$@" /reg:32; reg "$@" /reg:64; }

# ask VAR DEFAULT QUESTION
ask() {
    eval "v=\${$1:-}"
    if [ -z "$v" ]; then
        v=$2
        if [ -t 0 ]; then
            if [ "$2" = 1 ]; then hint='[Д/н]'; else hint='[д/Н]'; fi
            printf '\033[1;34m??\033[0m %s %s ' "$3" "$hint"
            read -r a || a=
            # в dash [ДдYy] сравнивает байты, поэтому только так
            case "$a" in y*|Y*|д*|Д*) v=1 ;; n*|N*|н*|Н*) v=0 ;; esac
        fi
    fi
    case "$v" in 0|1) ;; *) die "$1: ожидается 0 или 1, а не '$v'" ;; esac
    eval "$1=\$v"
}

byond_running() {
    for pid in $(pgrep -f 'BYOND.bin.(byond|dreamseeker)\.exe'); do
        p=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p')
        [ -n "$p" ] && [ "$(realpath -m "$p")" = "$(realpath -m "$WINEPREFIX")" ] && return 0
    done
    return 1
}

hypr_has_autostart() {
    grep -rqs --include='*.lua' --include='*.conf' 'layout-first\.py' "$HYPR"
}

layout_on_hyprland() {
    say "Обход русского ввода (Hyprland): $HYPR_SCRIPT"
    install -Dm755 "$REPO/hyprland/layout-first.py" "$HYPR_SCRIPT"
    if hypr_has_autostart; then
        say "Автозапуск layout-first.py уже есть в конфиге Hyprland, не трогаю"
    elif [ -f "$HYPR_CONF" ]; then
        cp -p "$HYPR_CONF" "$HYPR_CONF.bak-byond-wine"
        case "$HYPR_CONF" in
            *.lua) printf '\n-- %s {\n-- активная раскладка первой: обход русского ввода в Wine (byond-wine)\nhl.on("hyprland.start", function() hl.exec_cmd("python3 -I %s") end)\n-- %s }\n' \
                       "$MARK" "'$HYPR_SCRIPT'" "$MARK" >> "$HYPR_CONF" ;;
            *) printf '\n# %s {\n# активная раскладка первой: обход русского ввода в Wine (byond-wine)\nexec-once = python3 -I %s\n# %s }\n' \
                   "$MARK" "'$HYPR_SCRIPT'" "$MARK" >> "$HYPR_CONF" ;;
        esac
        say "Автозапуск добавлен в $HYPR_CONF (копия: $HYPR_CONF.bak-byond-wine)"
    else
        warn "не найден $HYPR_CONF, добавьте автозапуск $HYPR_SCRIPT сами"
    fi
    # у старых версий скрипта нет блокировки от второго экземпляра
    pgrep -f 'hypr/scripts/layout-first\.py' >/dev/null ||
        setsid -f python3 -I "$HYPR_SCRIPT" >/dev/null 2>&1 || true
    say "Не забудьте бинды на keycode: hyprland/binds.lua и hyprland/README.md"
}

layout_off_hyprland() {
    if grep -qs "$MARK {" "$HYPR_CONF"; then
        cp -p "$HYPR_CONF" "$HYPR_CONF.bak-byond-wine"
        sed -i "/$MARK {/,/$MARK }/d" "$HYPR_CONF"
        say "Обход русского ввода выключен: автозапуск убран из $HYPR_CONF (действует до перезахода)"
    fi
    if hypr_has_autostart; then
        say "В конфиге Hyprland остался ваш собственный автозапуск layout-first.py, его не трогаю:"
        grep -rls --include='*.lua' --include='*.conf' 'layout-first\.py' "$HYPR" | sed 's/^/    /'
    fi
}

layout_on_desktop() {
    say "Обход русского ввода: автозапуск layout-first.py"
    install -Dm755 "$REPO/desktop/layout-first.py" "$LF_DIR/layout-first.py"
    mkdir -p "$(dirname "$AUTOSTART")"
    cat > "$AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=BYOND: активная раскладка первой
Comment=Обход русского ввода в Wine (byond-wine)
Exec=python3 -I "$LF_DIR/layout-first.py"
OnlyShowIn=KDE;GNOME;Unity;
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
    if [ "$DE" = kde ] || [ "$DE" = gnome ]; then
        setsid -f python3 -I "$LF_DIR/layout-first.py" >/dev/null 2>&1 || true
    fi
}

layout_off_desktop() {
    [ -f "$AUTOSTART" ] || return 0
    say "Обход русского ввода выключен: убираю автозапуск (действует до перезахода)"
    rm -f "$AUTOSTART"
}

for cmd in "$WINE" winetricks winegcc cabextract curl python3 sha256sum; do
    command -v "$cmd" >/dev/null || die "не найдено: $cmd"
done
# установщик перезапускает wineserver префикса
byond_running && die "BYOND запущен в $WINEPREFIX, закройте его перед установкой"

# Вопросы сразу, до долгих шагов.
# Старые установки без conf: смотрим, был ли порт в реестре.
prev_cc=$(sed -n 's/^CHAT_CLEANER=\([01]\)$/\1/p' "$CONF" 2>/dev/null || true)
if [ -z "$prev_cc" ]; then
    if grep -qs 'remote-debugging-port' "$WINEPREFIX/user.reg"; then prev_cc=1; else prev_cc=0; fi
fi
if [ -z "${CHAT_CLEANER:-}" ]; then
    echo "Чистка чата раз в 30 минут (оставляет последние 100 сообщений) работает через"
    echo "отладочный порт WebView2 127.0.0.1:9222. Пока игра открыта, ЛЮБАЯ программа"
    echo "на этом компьютере сможет через него читать окна игры и выполнять в них код."
    echo "Без чистки рендерер чата за несколько часов игры заметно растёт в памяти."
fi
ask CHAT_CLEANER "$prev_cc" "Включить чистку чата и порт 9222?"

case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*) DE=kde ;;
    *GNOME*|*Unity*) DE=gnome ;;
    *Hyprland*) DE=hyprland ;;
    *) DE= ;;
esac
if [ -n "$DE" ] || [ -n "${LAYOUT_FIX:-}" ]; then
    if [ "$DE" = hyprland ]; then
        if hypr_has_autostart; then prev_lf=1; else prev_lf=0; fi
    elif [ -f "$AUTOSTART" ]; then prev_lf=1; else prev_lf=0; fi
    if [ -z "${LAYOUT_FIX:-}" ]; then
        echo "Wine печатает латиницей на русской раскладке, если она не первая в списке."
        echo "Обход: фоновый скрипт при каждом переключении ставит активную раскладку"
        echo "первой (меняет порядок раскладок в настройках окружения)."
        if [ "$DE" = hyprland ]; then
            echo "Hyprland ищет бинды по первой раскладке: когда первой станет ru, бинды на"
            echo "буквы (SUPER+Q и т. п.) перестанут работать, пока их не перевести на keycode"
            echo "(см. hyprland/binds.lua). Автозапуск добавляется в $HYPR_CONF."
        fi
    fi
    ask LAYOUT_FIX "$prev_lf" "Включить обход русского ввода (${DE:-KDE/GNOME})?"
else
    LAYOUT_FIX=0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Префикс: $WINEPREFIX ($("$WINE" --version))"
"$WINE" wineboot -i >/dev/null 2>&1
settle

# со встроенными d3dx9/d3dcompiler освещение рисуется полосами или белыми тайлами
say "winetricks: vcrun2022 corefonts dxvk d3dx9 d3dcompiler_43 d3dcompiler_47"
WINE="$WINE" winetricks -q vcrun2022 corefonts dxvk d3dx9 d3dcompiler_43 d3dcompiler_47

if ls "$WV2_DIR"/*/msedgewebview2.exe >/dev/null 2>&1; then
    say "WebView2 уже установлен"
else
    if [ -z "${WEBVIEW2_INSTALLER:-}" ]; then
        WEBVIEW2_INSTALLER="$TMP/MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
        say "Скачиваю WebView2"
        curl -fL -o "$WEBVIEW2_INSTALLER" "$WV2_URL"
    fi
    say "Устанавливаю WebView2"
    "$WINE" "$WEBVIEW2_INSTALLER" /silent /install || die "установщик WebView2 завершился с ошибкой"
    settle
    ls "$WV2_DIR"/*/msedgewebview2.exe >/dev/null 2>&1 || die "WebView2 не установился в $WV2_DIR"
fi

BIN="$WINEPREFIX/drive_c/Program Files (x86)/BYOND/bin"
if [ -f "$BIN/dreamseeker.exe" ]; then
    say "BYOND уже установлен"
else
    if [ -z "${BYOND_INSTALLER:-}" ]; then
        BYOND_INSTALLER="$TMP/${BYOND_VERSION}_byond.exe"
        say "Скачиваю BYOND $BYOND_VERSION"
        curl -fL -o "$BYOND_INSTALLER" \
            "https://www.byond.com/download/build/${BYOND_VERSION%%.*}/${BYOND_VERSION}_byond.exe"
    fi
    say "Запускаю установщик BYOND (пройдите его до конца, путь не меняйте)"
    "$WINE" "$BYOND_INSTALLER"
    settle
    [ -f "$BIN/dreamseeker.exe" ] || die "BYOND не установился в $BIN"
fi

# WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS BYOND перебивает своими аргументами,
# а policy из реестра работает всегда. Каждый renderer под Wine ~800 МБ.
say "Настройки WebView2"
reg 'HKCU\Software\Wine\AppDefaults\msedgewebview2.exe' /v version /d win7
WV2_ARGS=--renderer-process-limit=2
[ "$CHAT_CLEANER" = 1 ] && WV2_ARGS="$WV2_ARGS --remote-debugging-port=9222"
for root in HKCU HKLM; do
    for app in '*' byond.exe dreamseeker.exe; do
        reg3264 "$root\\Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments" \
            /v "$app" /d "$WV2_ARGS"
    done
done

# ЂЂЂЂ вместо кириллицы в maptext: встроенный usp10 отдаёт для растровых шрифтов
# коды символов вместо глифов. Встроенный d3dx9_43 текст рисует правильно, но
# ломает освещение, так что чиним через usp10 и только для dreamseeker.
say "usp10.dll из Windows XP SP3"
if [ ! -f "$XPSP3_FILE" ]; then
    mkdir -p "$(dirname "$XPSP3_FILE")"
    curl -fL -o "$XPSP3_FILE.part" "$XPSP3_URL"
    mv "$XPSP3_FILE.part" "$XPSP3_FILE"
fi
echo "$XPSP3_SHA  $XPSP3_FILE" | sha256sum -c --quiet || die "неверная контрольная сумма $XPSP3_FILE"
cabextract -q -d "$TMP" -L -F i386/usp10.dl_ "$XPSP3_FILE"
cabextract -q -d "$TMP" -L "$TMP/i386/usp10.dl_"
echo "$USP10_SHA  $TMP/usp10.dll" | sha256sum -c --quiet || die "неожиданный usp10.dll"
cp "$TMP/usp10.dll" "$BIN/usp10.dll"
reg 'HKCU\Software\Wine\AppDefaults\dreamseeker.exe\DllOverrides' /v usp10 /d native,builtin

# У Small Fonts в Wine только 7pt, а дисплеям нужен 5pt. MS Serif в Wine нет совсем,
# а FontSubstitutes BYOND игнорирует. Собираем растровые cp1251 из misc-fixed.
# Путь в реестре только полный, голое имя файла Wine не находит.
say "Шрифты Small Fonts и MS Serif (cp1251)"
FONTS="$WINEPREFIX/drive_c/windows/Fonts"
for p in 4:4x6:smallr:Small\ Fonts 5:5x8:smallr:Small\ Fonts 6:6x10:smallr:Small\ Fonts \
         5:5x8:msserif:MS\ Serif 6:6x10:msserif:MS\ Serif; do
    pt=${p%%:*}; rest=${p#*:}
    bdf=${rest%%:*}; rest=${rest#*:}
    file=${rest%%:*}$pt.fnt; face=${rest#*:}
    python3 -I "$REPO/fonts/bdf2fnt.py" "$REPO/fonts/$bdf.bdf" "$FONTS/$file" "$pt" "$face" >/dev/null
    reg3264 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' \
        /v "$face ${pt}pt Cyrillic" /d "C:\\windows\\Fonts\\$file"
done

say "Помощники в $FIX"
mkdir -p "$FIX/logs"
winegcc -b i686-windows -mwindows -O2 -o "$FIX/noflicker.exe" "$REPO/src/noflicker.c"
for exe in resetmode browsers waitwin; do
    winegcc -b i686-windows -O2 -o "$FIX/$exe.exe" "$REPO/src/$exe.c"
done
install -m755 "$REPO/src/pealign.py" "$REPO/src/chat-cleaner.py" "$REPO/src/reconnect-guard.py" "$FIX/"
install -m644 "$REPO/src/cdp.py" "$REPO/src/x11.py" "$FIX/"

say "Лаунчер"
install -m755 "$REPO/run-byond.sh" "$WINEPREFIX/run-byond.sh"
printf '%s\n' '# Создано install.sh. Чтобы поменять, запустите install.sh ещё раз.' \
    "CHAT_CLEANER=$CHAT_CLEANER" > "$CONF"
if [ "${NO_DESKTOP:-}" != 1 ]; then
    mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
    cat > "$HOME/.local/bin/byond" <<EOF
#!/bin/sh
setsid -f "$WINEPREFIX/run-byond.sh" "\$@" >/dev/null 2>&1
EOF
    chmod 755 "$HOME/.local/bin/byond"
    cat > "$HOME/.local/share/applications/byond.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=BYOND
Comment=BYOND (Wine)
Exec="$WINEPREFIX/run-byond.sh" %u
Icon=wine
Terminal=false
Categories=Game;
MimeType=x-scheme-handler/byond;
EOF
    command -v xdg-mime >/dev/null && xdg-mime default byond.desktop x-scheme-handler/byond || true
    command -v update-desktop-database >/dev/null && update-desktop-database -q "$HOME/.local/share/applications" || true
fi

case "$DE:$LAYOUT_FIX" in
    hyprland:1) layout_on_hyprland ;;
    hyprland:0) layout_off_hyprland ;;
    *:1) layout_on_desktop ;;
    *) layout_off_desktop ;;
esac

settle
say "Готово. Запуск: byond (или $WINEPREFIX/run-byond.sh)"
if [ "$CHAT_CLEANER" = 1 ]; then say "Порт 9222 включён. Выключить: CHAT_CLEANER=0 ./install.sh"; fi#!/bin/sh
# Ставит BYOND в отдельный префикс со всеми фиксами. Можно запускать повторно.
#
#   WINEPREFIX       ~/Games/byond
#   WINE             wine
#   BYOND_VERSION    516.1689
#   BYOND_INSTALLER  уже скачанный установщик
#   WEBVIEW2_INSTALLER  уже скачанный MicrosoftEdgeWebView2RuntimeInstallerX64.exe
#   NO_DESKTOP=1     без ~/.local/bin/byond и .desktop
#   CHAT_CLEANER=1|0 чистка чата (открывает порт отладки WebView2 на 127.0.0.1:9222)
#   LAYOUT_FIX=1|0   обход русского ввода (KDE, GNOME, Hyprland)
# CHAT_CLEANER и LAYOUT_FIX спрашиваются, если не заданы. Без терминала берётся прошлый
# выбор или "нет".
set -eu

REPO="$(cd "$(dirname "$0")" && pwd)"
export WINEPREFIX="${WINEPREFIX:-$HOME/Games/byond}"
export WINEARCH=win64
export WINEDEBUG=-all
WINE="${WINE:-wine}"
# wineserver из той же сборки, что и wine
WINESERVER="${WINESERVER:-$(dirname "$(command -v "$WINE" || echo /usr/bin/wine)")/wineserver}"
[ -x "$WINESERVER" ] || WINESERVER=wineserver
BYOND_VERSION="${BYOND_VERSION:-516.1689}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}/winetricks"
CONF="$WINEPREFIX/byond-wine.conf"
FIX="$WINEPREFIX/drive_c/byond-fix"

# Evergreen Standalone Installer x64
WV2_URL='https://go.microsoft.com/fwlink/?linkid=2124701'
WV2_DIR="$WINEPREFIX/drive_c/Program Files (x86)/Microsoft/EdgeWebView/Application"

# тот же файл, что качает winetricks winxpsp3, кэш общий
XPSP3_URL=http://www.download.windowsupdate.com/msdownload/update/software/dflt/2008/04/windowsxp-kb936929-sp3-x86-enu_c81472f7eeea2eca421e116cd4c03e2300ebfde4.exe
XPSP3_SHA=62e524a552db9f6fd22d469010ea4d7e28ee06fa615a1c34362129f808916654
XPSP3_FILE="$CACHE/winxpsp3/WindowsXP-KB936929-SP3-x86-ENU.exe"
USP10_SHA=41a703e314eb8e397586b585c93f6e8243eccd44297c240a15c82d01516c35eb

AUTOSTART="${XDG_CONFIG_HOME:-$HOME/.config}/autostart/byond-layout-first.desktop"
LF_DIR="${XDG_DATA_HOME:-$HOME/.local/share}/byond-wine"
HYPR="${XDG_CONFIG_HOME:-$HOME/.config}/hypr"
HYPR_SCRIPT="$HYPR/scripts/layout-first.py"
if [ -f "$HYPR/hyprland.lua" ]; then HYPR_CONF="$HYPR/hyprland.lua"; else HYPR_CONF="$HYPR/hyprland.conf"; fi
MARK='byond-wine: layout-first'

say() { printf '\033[1;32m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mВнимание:\033[0m %s\n' "$*" >&2; }
die() { printf '\033[1;31mОшибка:\033[0m %s\n' "$*" >&2; exit 1; }

reg() { "$WINE" reg add "$@" /f >/dev/null; }
# wineserver -w тут не подходит: после установки WebView2 в префиксе всегда висит
# MicrosoftEdgeUpdate.exe, и ожидание не кончается никогда
settle() { "$WINESERVER" -k 2>/dev/null || true; }
reg3264() { reg "$@" /reg:32; reg "$@" /reg:64; }

# ask VAR DEFAULT QUESTION
ask() {
    eval "v=\${$1:-}"
    if [ -z "$v" ]; then
        v=$2
        if [ -t 0 ]; then
            if [ "$2" = 1 ]; then hint='[Д/н]'; else hint='[д/Н]'; fi
            printf '\033[1;34m??\033[0m %s %s ' "$3" "$hint"
            read -r a || a=
            # в dash [ДдYy] сравнивает байты, поэтому только так
            case "$a" in y*|Y*|д*|Д*) v=1 ;; n*|N*|н*|Н*) v=0 ;; esac
        fi
    fi
    case "$v" in 0|1) ;; *) die "$1: ожидается 0 или 1, а не '$v'" ;; esac
    eval "$1=\$v"
}

byond_running() {
    for pid in $(pgrep -f 'BYOND.bin.(byond|dreamseeker)\.exe'); do
        p=$(tr '\0' '\n' < "/proc/$pid/environ" 2>/dev/null | sed -n 's/^WINEPREFIX=//p')
        [ -n "$p" ] && [ "$(realpath -m "$p")" = "$(realpath -m "$WINEPREFIX")" ] && return 0
    done
    return 1
}

hypr_has_autostart() {
    grep -rqs --include='*.lua' --include='*.conf' 'layout-first\.py' "$HYPR"
}

layout_on_hyprland() {
    say "Обход русского ввода (Hyprland): $HYPR_SCRIPT"
    install -Dm755 "$REPO/hyprland/layout-first.py" "$HYPR_SCRIPT"
    if hypr_has_autostart; then
        say "Автозапуск layout-first.py уже есть в конфиге Hyprland, не трогаю"
    elif [ -f "$HYPR_CONF" ]; then
        cp -p "$HYPR_CONF" "$HYPR_CONF.bak-byond-wine"
        case "$HYPR_CONF" in
            *.lua) printf '\n-- %s {\n-- активная раскладка первой: обход русского ввода в Wine (byond-wine)\nhl.on("hyprland.start", function() hl.exec_cmd("python3 -I %s") end)\n-- %s }\n' \
                       "$MARK" "'$HYPR_SCRIPT'" "$MARK" >> "$HYPR_CONF" ;;
            *) printf '\n# %s {\n# активная раскладка первой: обход русского ввода в Wine (byond-wine)\nexec-once = python3 -I %s\n# %s }\n' \
                   "$MARK" "'$HYPR_SCRIPT'" "$MARK" >> "$HYPR_CONF" ;;
        esac
        say "Автозапуск добавлен в $HYPR_CONF (копия: $HYPR_CONF.bak-byond-wine)"
    else
        warn "не найден $HYPR_CONF, добавьте автозапуск $HYPR_SCRIPT сами"
    fi
    # у старых версий скрипта нет блокировки от второго экземпляра
    pgrep -f 'hypr/scripts/layout-first\.py' >/dev/null ||
        setsid -f python3 -I "$HYPR_SCRIPT" >/dev/null 2>&1 || true
    say "Не забудьте бинды на keycode: hyprland/binds.lua и hyprland/README.md"
}

layout_off_hyprland() {
    if grep -qs "$MARK {" "$HYPR_CONF"; then
        cp -p "$HYPR_CONF" "$HYPR_CONF.bak-byond-wine"
        sed -i "/$MARK {/,/$MARK }/d" "$HYPR_CONF"
        say "Обход русского ввода выключен: автозапуск убран из $HYPR_CONF (действует до перезахода)"
    fi
    if hypr_has_autostart; then
        say "В конфиге Hyprland остался ваш собственный автозапуск layout-first.py, его не трогаю:"
        grep -rls --include='*.lua' --include='*.conf' 'layout-first\.py' "$HYPR" | sed 's/^/    /'
    fi
}

layout_on_desktop() {
    say "Обход русского ввода: автозапуск layout-first.py"
    install -Dm755 "$REPO/desktop/layout-first.py" "$LF_DIR/layout-first.py"
    mkdir -p "$(dirname "$AUTOSTART")"
    cat > "$AUTOSTART" <<EOF
[Desktop Entry]
Type=Application
Name=BYOND: активная раскладка первой
Comment=Обход русского ввода в Wine (byond-wine)
Exec=python3 -I "$LF_DIR/layout-first.py"
OnlyShowIn=KDE;GNOME;Unity;
NoDisplay=true
X-GNOME-Autostart-enabled=true
EOF
    if [ "$DE" = kde ] || [ "$DE" = gnome ]; then
        setsid -f python3 -I "$LF_DIR/layout-first.py" >/dev/null 2>&1 || true
    fi
}

layout_off_desktop() {
    [ -f "$AUTOSTART" ] || return 0
    say "Обход русского ввода выключен: убираю автозапуск (действует до перезахода)"
    rm -f "$AUTOSTART"
}

for cmd in "$WINE" winetricks winegcc cabextract curl python3 sha256sum; do
    command -v "$cmd" >/dev/null || die "не найдено: $cmd"
done
# установщик перезапускает wineserver префикса
byond_running && die "BYOND запущен в $WINEPREFIX, закройте его перед установкой"

# Вопросы сразу, до долгих шагов.
# Старые установки без conf: смотрим, был ли порт в реестре.
prev_cc=$(sed -n 's/^CHAT_CLEANER=\([01]\)$/\1/p' "$CONF" 2>/dev/null || true)
if [ -z "$prev_cc" ]; then
    if grep -qs 'remote-debugging-port' "$WINEPREFIX/user.reg"; then prev_cc=1; else prev_cc=0; fi
fi
if [ -z "${CHAT_CLEANER:-}" ]; then
    echo "Чистка чата раз в 30 минут (оставляет последние 100 сообщений) работает через"
    echo "отладочный порт WebView2 127.0.0.1:9222. Пока игра открыта, ЛЮБАЯ программа"
    echo "на этом компьютере сможет через него читать окна игры и выполнять в них код."
    echo "Без чистки рендерер чата за несколько часов игры заметно растёт в памяти."
fi
ask CHAT_CLEANER "$prev_cc" "Включить чистку чата и порт 9222?"

case "${XDG_CURRENT_DESKTOP:-}" in
    *KDE*) DE=kde ;;
    *GNOME*|*Unity*) DE=gnome ;;
    *Hyprland*) DE=hyprland ;;
    *) DE= ;;
esac
if [ -n "$DE" ] || [ -n "${LAYOUT_FIX:-}" ]; then
    if [ "$DE" = hyprland ]; then
        if hypr_has_autostart; then prev_lf=1; else prev_lf=0; fi
    elif [ -f "$AUTOSTART" ]; then prev_lf=1; else prev_lf=0; fi
    if [ -z "${LAYOUT_FIX:-}" ]; then
        echo "Wine печатает латиницей на русской раскладке, если она не первая в списке."
        echo "Обход: фоновый скрипт при каждом переключении ставит активную раскладку"
        echo "первой (меняет порядок раскладок в настройках окружения)."
        if [ "$DE" = hyprland ]; then
            echo "Hyprland ищет бинды по первой раскладке: когда первой станет ru, бинды на"
            echo "буквы (SUPER+Q и т. п.) перестанут работать, пока их не перевести на keycode"
            echo "(см. hyprland/binds.lua). Автозапуск добавляется в $HYPR_CONF."
        fi
    fi
    ask LAYOUT_FIX "$prev_lf" "Включить обход русского ввода (${DE:-KDE/GNOME})?"
else
    LAYOUT_FIX=0
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

say "Префикс: $WINEPREFIX ($("$WINE" --version))"
"$WINE" wineboot -i >/dev/null 2>&1
settle

# со встроенными d3dx9/d3dcompiler освещение рисуется полосами или белыми тайлами
say "winetricks: vcrun2022 corefonts dxvk d3dx9 d3dcompiler_43 d3dcompiler_47"
WINE="$WINE" winetricks -q vcrun2022 corefonts dxvk d3dx9 d3dcompiler_43 d3dcompiler_47

if ls "$WV2_DIR"/*/msedgewebview2.exe >/dev/null 2>&1; then
    say "WebView2 уже установлен"
else
    if [ -z "${WEBVIEW2_INSTALLER:-}" ]; then
        WEBVIEW2_INSTALLER="$TMP/MicrosoftEdgeWebView2RuntimeInstallerX64.exe"
        say "Скачиваю WebView2"
        curl -fL -o "$WEBVIEW2_INSTALLER" "$WV2_URL"
    fi
    say "Устанавливаю WebView2"
    "$WINE" "$WEBVIEW2_INSTALLER" /silent /install || die "установщик WebView2 завершился с ошибкой"
    settle
    ls "$WV2_DIR"/*/msedgewebview2.exe >/dev/null 2>&1 || die "WebView2 не установился в $WV2_DIR"
fi

BIN="$WINEPREFIX/drive_c/Program Files (x86)/BYOND/bin"
if [ -f "$BIN/dreamseeker.exe" ]; then
    say "BYOND уже установлен"
else
    if [ -z "${BYOND_INSTALLER:-}" ]; then
        BYOND_INSTALLER="$TMP/${BYOND_VERSION}_byond.exe"
        say "Скачиваю BYOND $BYOND_VERSION"
        curl -fL -o "$BYOND_INSTALLER" \
            "https://www.byond.com/download/build/${BYOND_VERSION%%.*}/${BYOND_VERSION}_byond.exe"
    fi
    say "Запускаю установщик BYOND (пройдите его до конца, путь не меняйте)"
    "$WINE" "$BYOND_INSTALLER"
    settle
    [ -f "$BIN/dreamseeker.exe" ] || die "BYOND не установился в $BIN"
fi

# WEBVIEW2_ADDITIONAL_BROWSER_ARGUMENTS BYOND перебивает своими аргументами,
# а policy из реестра работает всегда. Каждый renderer под Wine ~800 МБ.
say "Настройки WebView2"
reg 'HKCU\Software\Wine\AppDefaults\msedgewebview2.exe' /v version /d win7
WV2_ARGS=--renderer-process-limit=2
[ "$CHAT_CLEANER" = 1 ] && WV2_ARGS="$WV2_ARGS --remote-debugging-port=9222"
for root in HKCU HKLM; do
    for app in '*' byond.exe dreamseeker.exe; do
        reg3264 "$root\\Software\\Policies\\Microsoft\\Edge\\WebView2\\AdditionalBrowserArguments" \
            /v "$app" /d "$WV2_ARGS"
    done
done

# ЂЂЂЂ вместо кириллицы в maptext: встроенный usp10 отдаёт для растровых шрифтов
# коды символов вместо глифов. Встроенный d3dx9_43 текст рисует правильно, но
# ломает освещение, так что чиним через usp10 и только для dreamseeker.
say "usp10.dll из Windows XP SP3"
if [ ! -f "$XPSP3_FILE" ]; then
    mkdir -p "$(dirname "$XPSP3_FILE")"
    curl -fL -o "$XPSP3_FILE.part" "$XPSP3_URL"
    mv "$XPSP3_FILE.part" "$XPSP3_FILE"
fi
echo "$XPSP3_SHA  $XPSP3_FILE" | sha256sum -c --quiet || die "неверная контрольная сумма $XPSP3_FILE"
cabextract -q -d "$TMP" -L -F i386/usp10.dl_ "$XPSP3_FILE"
cabextract -q -d "$TMP" -L "$TMP/i386/usp10.dl_"
echo "$USP10_SHA  $TMP/usp10.dll" | sha256sum -c --quiet || die "неожиданный usp10.dll"
cp "$TMP/usp10.dll" "$BIN/usp10.dll"
reg 'HKCU\Software\Wine\AppDefaults\dreamseeker.exe\DllOverrides' /v usp10 /d native,builtin

# У Small Fonts в Wine только 7pt, а дисплеям нужен 5pt. MS Serif в Wine нет совсем,
# а FontSubstitutes BYOND игнорирует. Собираем растровые cp1251 из misc-fixed.
# Путь в реестре только полный, голое имя файла Wine не находит.
say "Шрифты Small Fonts и MS Serif (cp1251)"
FONTS="$WINEPREFIX/drive_c/windows/Fonts"
for p in 4:4x6:smallr:Small\ Fonts 5:5x8:smallr:Small\ Fonts 6:6x10:smallr:Small\ Fonts \
         5:5x8:msserif:MS\ Serif 6:6x10:msserif:MS\ Serif; do
    pt=${p%%:*}; rest=${p#*:}
    bdf=${rest%%:*}; rest=${rest#*:}
    file=${rest%%:*}$pt.fnt; face=${rest#*:}
    python3 -I "$REPO/fonts/bdf2fnt.py" "$REPO/fonts/$bdf.bdf" "$FONTS/$file" "$pt" "$face" >/dev/null
    reg3264 'HKLM\Software\Microsoft\Windows NT\CurrentVersion\Fonts' \
        /v "$face ${pt}pt Cyrillic" /d "C:\\windows\\Fonts\\$file"
done

say "Помощники в $FIX"
mkdir -p "$FIX/logs"
winegcc -b i686-windows -mwindows -O2 -o "$FIX/noflicker.exe" "$REPO/src/noflicker.c"
for exe in resetmode browsers waitwin; do
    winegcc -b i686-windows -O2 -o "$FIX/$exe.exe" "$REPO/src/$exe.c"
done
install -m755 "$REPO/src/pealign.py" "$REPO/src/chat-cleaner.py" "$REPO/src/reconnect-guard.py" "$FIX/"
install -m644 "$REPO/src/cdp.py" "$REPO/src/x11.py" "$FIX/"

say "Лаунчер"
install -m755 "$REPO/run-byond.sh" "$WINEPREFIX/run-byond.sh"
printf '%s\n' '# Создано install.sh. Чтобы поменять, запустите install.sh ещё раз.' \
    "CHAT_CLEANER=$CHAT_CLEANER" > "$CONF"
if [ "${NO_DESKTOP:-}" != 1 ]; then
    mkdir -p "$HOME/.local/bin" "$HOME/.local/share/applications"
    cat > "$HOME/.local/bin/byond" <<EOF
#!/bin/sh
setsid -f "$WINEPREFIX/run-byond.sh" "\$@" >/dev/null 2>&1
EOF
    chmod 755 "$HOME/.local/bin/byond"
    cat > "$HOME/.local/share/applications/byond.desktop" <<EOF
[Desktop Entry]
Type=Application
Name=BYOND
Comment=BYOND (Wine)
Exec="$WINEPREFIX/run-byond.sh" %u
Icon=wine
Terminal=false
Categories=Game;
MimeType=x-scheme-handler/byond;
EOF
    command -v xdg-mime >/dev/null && xdg-mime default byond.desktop x-scheme-handler/byond || true
    command -v update-desktop-database >/dev/null && update-desktop-database -q "$HOME/.local/share/applications" || true
fi

case "$DE:$LAYOUT_FIX" in
    hyprland:1) layout_on_hyprland ;;
    hyprland:0) layout_off_hyprland ;;
    *:1) layout_on_desktop ;;
    *) layout_off_desktop ;;
esac

settle
say "Готово. Запуск: byond (или $WINEPREFIX/run-byond.sh)"
if [ "$CHAT_CLEANER" = 1 ]; then say "Порт 9222 включён. Выключить: CHAT_CLEANER=0 ./install.sh"; fi
