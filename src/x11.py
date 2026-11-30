# Кусок X11-клиента ровно под reconnect-guard: дерево окон и свойства, только stdlib.
# winex11 пишет в каждое окно _NET_WM_PID (unix PID процесса) и _NET_WM_NAME,
# этого хватает, чтобы не зависеть от hyprctl/kdotool и работать в любом окружении
# (XWayland тоже X-сервер). Только локальный дисплей.
import os
import re
import socket
import struct

VIEWABLE = 2


def _pad(n):
    return -n % 4


def _auth(num):
    path = os.environ.get("XAUTHORITY") or os.path.expanduser("~/.Xauthority")
    try:
        d = open(path, "rb").read()
    except OSError:
        return b"", b""  # Xwayland в Hyprland, например, без авторизации
    host = socket.gethostname().encode()
    i = 0
    while i + 2 <= len(d):
        fam, = struct.unpack_from(">H", d, i)
        i += 2
        f = []
        for _ in range(4):  # адрес, номер дисплея, имя, данные
            n, = struct.unpack_from(">H", d, i)
            f.append(d[i + 2:i + 2 + n])
            i += 2 + n
        # 256 FamilyLocal, 65535 FamilyWild
        if (fam == 65535 or fam == 256 and f[0] == host) and f[1] in (b"", num.encode()) \
                and f[2] == b"MIT-MAGIC-COOKIE-1":
            return f[2], f[3]
    return b"", b""


class Display:
    def __init__(self, name=None):
        m = re.fullmatch(r"(?:unix)?:(\d+)(?:\.\d+)?", name or os.environ.get("DISPLAY", ""))
        if not m:
            raise ConnectionError("DISPLAY не локальный: %r" % (name or os.environ.get("DISPLAY")))
        num = m.group(1)
        self.sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
        self.sock.settimeout(5)
        try:
            self.sock.connect("/tmp/.X11-unix/X" + num)
        except OSError:
            self.sock.connect("\0/tmp/.X11-unix/X" + num)  # абстрактный сокет
        aname, adata = _auth(num)
        self.sock.sendall(struct.pack("<BxHHHHxx", 0x6C, 11, 0, len(aname), len(adata))
                          + aname + b"\0" * _pad(len(aname)) + adata + b"\0" * _pad(len(adata)))
        self.buf = b""
        hdr = self._read(8)
        body = self._read(4 * struct.unpack_from("<H", hdr, 6)[0])
        if hdr[0] != 1:
            raise ConnectionError("X-сервер отказал: %s" % body[:hdr[1]].decode(errors="replace"))
        vlen, = struct.unpack_from("<H", body, 16)
        nfmt = body[21]
        self.root, = struct.unpack_from("<I", body, 32 + vlen + _pad(vlen) + 8 * nfmt)
        self.seq = 0
        self.atoms = {}

    def _read(self, n):
        while len(self.buf) < n:
            chunk = self.sock.recv(65536)
            if not chunk:
                raise ConnectionError("X-сервер закрыл соединение")
            self.buf += chunk
        out, self.buf = self.buf[:n], self.buf[n:]
        return out

    def _call(self, req):
        """-> тело ответа или None, если X ответил ошибкой (окно уже исчезло и т. п.)"""
        self.sock.sendall(req)
        self.seq = (self.seq + 1) & 0xFFFF
        while True:
            r = self._read(32)
            seq, = struct.unpack_from("<H", r, 2)
            if r[0] == 1:
                r += self._read(4 * struct.unpack_from("<I", r, 4)[0])
            if seq != self.seq:
                continue  # события и чужие ответы нам не нужны
            if r[0] == 0:
                return None
            if r[0] == 1:
                return r

    def atom(self, name):
        if name not in self.atoms:
            n = name.encode()
            r = self._call(struct.pack("<BBHHxx", 16, 0, 2 + (len(n) + _pad(len(n))) // 4, len(n))
                           + n + b"\0" * _pad(len(n)))
            self.atoms[name] = struct.unpack_from("<I", r, 8)[0] if r else 0
        return self.atoms[name]

    def prop(self, win, name):
        r = self._call(struct.pack("<BBHIIIII", 20, 0, 6, win, self.atom(name), 0, 0, 4096))
        if not r or not struct.unpack_from("<I", r, 8)[0]:  # нет такого свойства
            return None
        n, = struct.unpack_from("<I", r, 16)
        return r[32:32 + n * r[1] // 8]

    def children(self, win):
        r = self._call(struct.pack("<BxHI", 15, 2, win))
        if not r:
            return []
        n, = struct.unpack_from("<H", r, 16)
        return list(struct.unpack_from("<%dI" % n, r, 32))

    def viewable(self, win):
        r = self._call(struct.pack("<BxHI", 3, 2, win))
        return bool(r) and r[26] == VIEWABLE

    def pid(self, win):
        v = self.prop(win, "_NET_WM_PID")
        return struct.unpack("<I", v[:4])[0] if v and len(v) >= 4 else None

    def close(self):
        try:
            self.sock.close()
        except OSError:
            pass
