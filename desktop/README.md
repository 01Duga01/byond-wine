# layout-first (KDE, GNOME)

Ставит активную раскладку первой в списке при каждом переключении, чтобы Wine
вводил символы активной раскладки.

- KDE Plasma 5/6: сигнал `layoutChanged` (`org.kde.keyboard`, D-Bus), порядок
  пишется в `~/.config/kxkbrc` (`LayoutList`, `VariantList`, `DisplayNames`),
  затем `reloadConfig` и `setLayout(0)`.
- GNOME: `gsettings monitor` на `org.gnome.desktop.input-sources mru-sources`,
  порядок пишется в `sources`.

Зависимости: python3, gdbus (glib2); для KDE ещё kreadconfig6/kwriteconfig6 (или 5).

## Установка

`LAYOUT_FIX=1 ./install.sh`. Скрипт копируется в `~/.local/share/byond-wine/`,
автозапуск в `~/.config/autostart/byond-layout-first.desktop`.

Вручную:

```sh
python3 layout-first.py            # следить
python3 layout-first.py --once     # исправить один раз
python3 layout-first.py --de kde   # если XDG_CURRENT_DESKTOP не определяется
```

Сообщения: `journalctl --user -b | grep layout-first`.

## Ограничения

- Не проверялось в реальной сессии KDE/GNOME.
- При трёх и более раскладках переключение "на следующую" работает только между
  двумя последними. Для остальных нужны отдельные сочетания клавиш.
- KDE: с политикой переключения "для окна" или "для приложения" раскладки окон
  будут путаться. Нужна "глобально".

## Отключение

`LAYOUT_FIX=0 ./install.sh` или удалить `~/.config/autostart/byond-layout-first.desktop`.
