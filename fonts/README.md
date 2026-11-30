# Шрифты

`4x6.bdf`, `5x8.bdf`, `6x10.bdf`: X11 misc-fixed (ucs-fonts, Markus Kuhn),
public domain.

`bdf2fnt.py` конвертирует BDF в растровый Windows `.fnt` (FNT 2.0), cp1251,
0x20-0xFF:

    python3 bdf2fnt.py <in.bdf> <out.fnt> <pt> [face]

`face` по умолчанию `Small Fonts`.

| Файл | Шрифт | Высота | Источник |
|---|---|---|---|
| smallr4.fnt | Small Fonts 4pt | 6px | 4x6 |
| smallr5.fnt | Small Fonts 5pt | 8px | 5x8 |
| smallr6.fnt | Small Fonts 6pt | 10px | 6x10 |
| msserif5.fnt | MS Serif 5pt | 8px | 5x8 |
| msserif6.fnt | MS Serif 6pt | 10px | 6x10 |
