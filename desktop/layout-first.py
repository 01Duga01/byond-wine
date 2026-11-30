#!/usr/bin/env python3
"""Держит активную раскладку первой в списке (KDE Plasma, GNOME).

winex11 переводит клавиши по первой группе XKB, поэтому Wine печатает латиницей,
если первой стоит us. Здесь на каждое переключение раскладка переставляется в начало.

  layout-first.py [--once] [--de kde|gnome]
"""
import ast
import fcntl
import os
import re
import shutil
import subprocess
import sys
import time


def log(msg):
    print("layout-first: " + msg, file=sys.stderr, flush=True)


def run(*args):
    try:
        r = subprocess.run(args, capture_output=True, text=True, timeout=10)
    except (OSError, subprocess.SubprocessError) as e:
        log("%s: %s" % (args[0], e))
        return None
    if r.returncode:
        log("%s: %s" % (" ".join(args[:4]), r.stderr.strip()))
        return None
    return r.stdout.strip()


def to_front(items, i):
    items = list(items)
    items.insert(0, items.pop(i))
    return items


def watch(cmd, triggers, fix):
    while True:
        fix()
        try:
            with subprocess.Popen(cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True) as p:
                for line in p.stdout:
                    if any(t in line for t in triggers):
                        fix()
        except OSError as e:
            log("%s: %s" % (cmd[0], e))
        time.sleep(2)


# GNOME: mru-sources начинается с текущего источника, переставляем sources

SCHEMA = "org.gnome.desktop.input-sources"


def parse_sources(text):
    if text is None:
        return []
    text = text.strip()
    if text.startswith("@"):  # "@a(ss) []"
        text = text.split(" ", 1)[1] if " " in text else "[]"
    try:
        return [tuple(x) for x in ast.literal_eval(text)]
    except (ValueError, SyntaxError, TypeError):
        log("не разобрал: %r" % text)
        return []


def gnome_fix():
    sources = parse_sources(run("gsettings", "get", SCHEMA, "sources"))
    mru = parse_sources(run("gsettings", "get", SCHEMA, "mru-sources"))
    if not sources or not mru or mru[0] not in sources or sources[0] == mru[0]:
        return
    new = to_front(sources, sources.index(mru[0]))
    log("GNOME: %s" % ", ".join(s[1] for s in new))
    run("gsettings", "set", SCHEMA, "sources", "[" + ", ".join("(%r, %r)" % s for s in new) + "]")


def gnome(once):
    if once:
        return gnome_fix()
    watch(["gsettings", "monitor", SCHEMA, "mru-sources"], ["mru-sources"], gnome_fix)


# KDE: порядок живёт в kxkbrc, после записи просим KWin/kded перечитать

KBUS = ["--session", "--dest", "org.kde.keyboard", "--object-path", "/Layouts"]
KEYS = ("LayoutList", "VariantList", "DisplayNames")
warned = set()


def ktool(name):
    return shutil.which(name + "6") or shutil.which(name + "5")


def kread(key):
    return run(ktool("kreadconfig"), "--file", "kxkbrc", "--group", "Layout", "--key", key) or ""


def kwrite(key, value):
    run(ktool("kwriteconfig"), "--file", "kxkbrc", "--group", "Layout", "--key", key, value)


def kde_index():
    out = run("gdbus", "call", *KBUS, "--method", "org.kde.KeyboardLayouts.getLayout")
    m = re.fullmatch(r"\((?:uint32 )?(\d+),\)", out or "")
    return int(m.group(1)) if m else None


def warn_once(key, msg):
    if key not in warned:
        warned.add(key)
        log(msg)


def kde_fix():
    idx = kde_index()
    if not idx:  # None: KWin ещё не поднялся, 0: и так первая
        return
    cur = {k: kread(k).split(",") if kread(k) else [] for k in KEYS}
    n = len(cur["LayoutList"])
    if idx >= n:
        warn_once("nolist", "KDE: раскладки не заданы в Параметрах системы (kxkbrc), "
                  "переставлять нечего. Добавьте их в Клавиатура -> Раскладки.")
        return
    if kread("SwitchMode") not in ("", "Global"):
        # KDE помнит у окон номер раскладки, а номера сейчас поедут
        warn_once("mode", "KDE: политика переключения не 'Глобально', раскладки окон "
                  "запоминаются по номеру и после перестановки могут путаться.")
    for k in KEYS:
        vals = (cur[k] + [""] * n)[:n]
        cur[k] = to_front(vals, idx)
    log("KDE: %s" % ",".join(cur["LayoutList"]))
    for k in KEYS:
        kwrite(k, ",".join(cur[k]))
    run("gdbus", "emit", "--session", "--object-path", "/Layouts",
        "--signal", "org.kde.keyboard.reloadConfig")
    # после reloadConfig номер группы может остаться старым
    for _ in range(5):
        time.sleep(0.2)
        if kde_index() == 0:
            return
        run("gdbus", "call", *KBUS, "--method", "org.kde.KeyboardLayouts.setLayout", "uint32 0")


def kde(once):
    if not (ktool("kreadconfig") and ktool("kwriteconfig")):
        sys.exit("layout-first: нужны kreadconfig6 и kwriteconfig6 (пакет kconfig)")
    if once:
        return kde_fix()
    # "is owned by" значит KWin появился на шине (вход в сеанс, перезапуск)
    watch(["gdbus", "monitor", *KBUS], ["layoutChanged", "is owned by"], kde_fix)


def main():
    args = sys.argv[1:]
    once = "--once" in args
    desk = os.environ.get("XDG_CURRENT_DESKTOP", "")
    if "--de" in args[:-1]:
        de = args[args.index("--de") + 1]
    elif "KDE" in desk.upper().split(":"):
        de = "kde"
    elif {"GNOME", "UNITY"} & set(desk.upper().split(":")):
        de = "gnome"
    else:
        de = None

    if de not in ("kde", "gnome"):
        if "HYPRLAND" in desk.upper():
            sys.exit("layout-first: для Hyprland есть hyprland/layout-first.py")
        sys.exit("layout-first: окружение не KDE и не GNOME (XDG_CURRENT_DESKTOP=%s), "
                 "укажите --de kde|gnome" % desk)
    need = "gdbus" if de == "kde" else "gsettings"
    if not shutil.which(need):
        sys.exit("layout-first: нет %s" % need)

    if not once:
        lock = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "byond-layout-first.lock"), "w")
        try:
            fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
        except OSError:
            return
    (kde if de == "kde" else gnome)(once)


if __name__ == "__main__":
    try:
        main()
    except KeyboardInterrupt:
        pass
