#!/usr/bin/env python3
"""Держит активную раскладку первой в kb_layout.

winex11 переводит клавиши по первой группе XKB, поэтому BYOND печатает латиницей
на ru, если первой стоит us. Ловим activelayout в сокете Hyprland и переставляем.
"""
import fcntl
import json
import os
import socket
import subprocess
import time


def hyprctl(*args):
    return subprocess.run(["hyprctl", *args], capture_output=True, text=True).stdout


def fix_layout():
    try:
        kbs = json.loads(hyprctl("devices", "-j"))["keyboards"]
    except (ValueError, KeyError):
        return
    kb = next((k for k in kbs if k.get("main")), None)
    if not kb:
        return
    order = kb["layout"].split(",")
    idx = kb.get("active_layout_index", 0)
    if idx <= 0 or idx >= len(order):
        return
    order.insert(0, order.pop(idx))
    layouts = ",".join(order)
    # eval есть только с Lua-конфигом, в классическом отвечает "unknown request"
    if hyprctl("eval", 'hl.config({ input = { kb_layout = "%s" } })' % layouts).strip() != "ok":
        hyprctl("keyword", "input:kb_layout", layouts)
    # Hyprland оставляет номер группы прежним
    hyprctl("switchxkblayout", "all", "0")


def main():
    lock = open(os.path.join(os.environ.get("XDG_RUNTIME_DIR", "/tmp"), "byond-layout-first.lock"), "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return  # уже запущен
    path = os.path.join(os.environ["XDG_RUNTIME_DIR"], "hypr",
                        os.environ["HYPRLAND_INSTANCE_SIGNATURE"], ".socket2.sock")
    while True:
        try:
            with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as s:
                s.connect(path)
                buf = b""
                while chunk := s.recv(4096):
                    buf += chunk
                    *lines, buf = buf.split(b"\n")
                    if any(l.startswith(b"activelayout>>") for l in lines):
                        fix_layout()
        except OSError:
            pass
        time.sleep(2)


if __name__ == "__main__":
    main()
