# byond-wine

[English](README.en.md)

Набор фиксов для запуска BYOND 516 (Space Station 13) под Wine на Linux.
Устанавливает BYOND в отдельный префикс и настраивает его.

Проверено с Wine 11.22, BYOND 516.1689, WebView2 158.

Причины проблем и подробности исправлений: [NOTES.md](NOTES.md).

## Зависимости

wine, winetricks, cabextract, curl, python3, iproute2 (`ss`), winegcc (входит в
Wine), Vulkan-драйвер.

## Установка

```sh
git clone https://github.com/01Duga01/byond-wine && cd byond-wine
./install.sh
```

Префикс по умолчанию `~/Games/byond`, другой задаётся через `WINEPREFIX`.
Установщик BYOND проходится вручную, путь установки менять нельзя. Повторный
запуск `install.sh` безопасен.

WebView2 (Evergreen Standalone Installer x64) скачивается с сайта Microsoft и
ставится автоматически, если его ещё нет в префиксе. BYOND во время установки
должен быть закрыт.

Переменные:

| Переменная | По умолчанию | |
|---|---|---|
| `WINEPREFIX` | `~/Games/byond` | |
| `BYOND_VERSION` | `516.1689` | |
| `BYOND_INSTALLER` | | путь к уже скачанному установщику BYOND |
| `WEBVIEW2_INSTALLER` | | путь к уже скачанному установщику WebView2 |
| `NO_DESKTOP=1` | | не создавать `~/.local/bin/byond` и .desktop |
| `CHAT_CLEANER` | `0` | очистка чата, см. ниже |
| `LAYOUT_FIX` | `0` | обход раскладки, см. ниже |

Если `CHAT_CLEANER` или `LAYOUT_FIX` не заданы, установщик спрашивает.

Запуск: `byond`, ярлык в меню или ссылка `byond://host:port`.

## Что исправляется

- Освещение (полосы, белые тайлы): нативные d3dx9 и d3dcompiler, DXVK.
- Расход памяти WebView2: `--renderer-process-limit=2` через политику в реестре
  и выравнивание секций `msedge.dll` по страницам (`src/pealign.py`), чтобы Wine
  отображал их из файла, а не копировал в каждый процесс. В сумме примерно с
  14 до 4 ГБ.
- Мерцание карты поверх HTML-окон: `noflicker.exe` снимает `WS_EX_TRANSPARENT`
  с контейнеров браузера.
- Кириллица в maptext: нативный `usp10.dll` из Windows XP SP3 для
  dreamseeker.exe. Встроенный usp10 возвращает коды символов вместо индексов
  глифов для растровых шрифтов.
- Шрифты: растровые `Small Fonts` 4/5/6pt и `MS Serif` 5/6pt в cp1251 из X11
  misc-fixed (`fonts/`).
- Зависание клиента после рестарта сервера и пустое окно ввода tgui-say:
  `reconnect-guard.py` перезапускает клиент.
- Режим экрана 800x600: `noflicker.exe` возвращает родное разрешение и пишет
  лог в `C:\byond-fix\modechange.log`.

`usp10.dll` не входит в репозиторий, `install.sh` скачивает пакет XP SP3 с
серверов Microsoft и проверяет контрольную сумму.

## Очистка чата

`chat-cleaner.py` раз в 30 минут оставляет в чате последние 100 сообщений.
Требует отладочный порт WebView2 на `127.0.0.1:9222`, через который любой
локальный процесс получает доступ к окнам игры. По умолчанию выключено.

## Раскладка

Wine (winex11) преобразует нажатия по первой раскладке XKB, а не по активной,
поэтому в BYOND вводится латиница. Обход: держать активную раскладку первой.

- KDE, GNOME: [desktop/](desktop/)
- Hyprland: [hyprland/](hyprland/)

Ставится через `LAYOUT_FIX=1`.

## Известные проблемы

- Причина зависания после рестарта сервера и потери tgui-say не найдена.
  Каждое переподключение без BYOND Membership включает 15-секундную заставку.
- Причина смены режима экрана не найдена, предположительно DXVK.
- Wayland-драйвер Wine не поддерживается: окна WebView2 не отображаются.
- Обход раскладки для KDE и GNOME не проверялся в реальной сессии.
- `reconnect-guard.py` проверен только в Hyprland. В KDE и GNOME правила по
  заголовку окна и по tgui-say (окна читаются через X11) не проверялись.

## Логи

`$WINEPREFIX/drive_c/byond-fix/logs/` и `$WINEPREFIX/drive_c/byond-fix/modechange.log`.
Вывод Wine лаунчер отключает, для отладки: `WINEDEBUG= ~/Games/byond/run-byond.sh`.

## Лицензия

MIT. Шрифты misc-fixed: public domain.
