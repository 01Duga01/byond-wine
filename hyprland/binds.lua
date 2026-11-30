-- Hyprland ищет бинды по первой раскладке, а с layout-first.py первой бывает ru.
-- Поэтому буквы вешаем на keycode: bind(...) вместо hl.bind(...).
local KEYCODES = {
    Q = 24, W = 25, E = 26, R = 27, T = 28, Y = 29, U = 30, I = 31, O = 32, P = 33,
    A = 38, S = 39, D = 40, F = 41, G = 42, H = 43, J = 44, K = 45, L = 46,
    Z = 52, X = 53, C = 54, V = 55, B = 56, N = 57, M = 58,
    comma = 59, period = 60, slash = 61, semicolon = 47, apostrophe = 48,
    bracketleft = 34, bracketright = 35, minus = 20, equal = 21, grave = 49, backslash = 51,
}
local function bind(keys, ...)
    keys = keys:gsub("([^%s+]+)$", function(k)
        local code = KEYCODES[k] or KEYCODES[k:upper()]
        return code and ("code:" .. code) or k
    end)
    return hl.bind(keys, ...)
end

-- пример:
-- bind("SUPER + Q", hl.dsp.window.close())
