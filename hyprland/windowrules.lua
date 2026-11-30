-- трей Wine (explorer.exe без заголовка): прячем и не даём фокус, иначе он
-- открывает спецстол поверх всего и игра запускается прямо в нём
hl.window_rule({
    match            = { class = "^(explorer\\.exe)$", title = "^$" },
    workspace        = "special:byondtray silent",
    no_initial_focus = true,
    no_focus         = true,
    suppress_event   = "activate activatefocus",
})

-- ПКМ-меню BYOND это окно dreamseeker.exe без заголовка. Если у вас есть правило
-- "все плавающие .exe по центру", меню уезжает в центр экрана. Исключите пустой заголовок:
--   match = { class = "^(.*\\.exe)$", title = "^(.+)$", float = true }

