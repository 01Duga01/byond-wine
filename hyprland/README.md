# Hyprland

## Трей Wine

Окно трея Wine (`explorer.exe` без заголовка) может получить фокус внутри special
workspace, после чего Hyprland показывает его поверх всех рабочих столов, и
клиент открывается в нём. Правило окна: [windowrules.lua](windowrules.lua)
(Lua-конфиг) или [windowrules.conf](windowrules.conf) (не проверялось).
`run-byond.sh` дополнительно переносит окно трея в `special:byondtray`.

## Раскладка

[layout-first.py](layout-first.py) слушает событие `activelayout` в сокете
Hyprland и ставит активную раскладку первой.

`LAYOUT_FIX=1 ./install.sh` копирует скрипт в `~/.config/hypr/scripts/` и
добавляет автозапуск в конец `hyprland.lua` (или `hyprland.conf`) между маркерами
`byond-wine: layout-first { ... }`, предварительно сохранив `*.bak-byond-wine`.
Если `layout-first.py` уже упоминается в конфиге, конфиг не меняется.
`LAYOUT_FIX=0` удаляет блок.

Вручную: скопировать скрипт в `~/.config/hypr/scripts/` и добавить в автозапуск
([autostart.lua](autostart.lua) или
`exec-once = python3 -I ~/.config/hypr/scripts/layout-first.py`).

Раскладки меняются через `hyprctl eval` (Lua-конфиг), при ответе
`unknown request` через `hyprctl keyword`. Второй вариант не проверялся.

### Бинды

Hyprland сопоставляет бинды по первой раскладке, поэтому бинды на буквы
перестают работать, когда первой становится нелатинская. Их нужно назначать по
keycode, см. обёртку `bind()` в [binds.lua](binds.lua). Установщик бинды не
меняет.

## Контекстное меню

Контекстное меню BYOND открывается в окне `dreamseeker.exe` без заголовка.
Правила, центрирующие плавающие окна `.exe`, переносят его в центр экрана.
Добавьте в такое правило `title = "^(.+)$"`, см. [windowrules.lua](windowrules.lua).
