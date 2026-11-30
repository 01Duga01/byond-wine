hl.on("hyprland.start", function ()
    -- активная раскладка всегда первой: иначе Wine (BYOND) печатает латиницей на русской
    hl.exec_cmd("python3 -I ~/.config/hypr/scripts/layout-first.py")
end)
