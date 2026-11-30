#!/usr/bin/env python3
# Сторож для dreamseeker под Wine. Ловит две поломки:
#  - после рестарта сервера клиент перестаёт читать сокет и висит на
#    "automatically reconnect" (данные копятся в Recv-Q и не уходят);
#  - окно ввода tgui-say после входа остаётся about:blank.
# В обоих случаях клиент убивается и запускается заново на тот же сервер.
# Лог: drive_c/byond-fix/logs/reconnect-guard.log
import fcntl
import glob
import os
import re
import signal
import socket
import struct
import subprocess
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import x11  # noqa: E402

POLL = 1
STUCK = 3          # сек: очередь не меняется / окно без заголовка
GRACE = 60         # клиент моложе этого ещё грузится, по заголовку не трогаем
SAY_DELAY = 3
SAY_DELAY_SLOW = 30  # после 3 перезапусков по tgui-say за 10 минут

PREFIX = os.path.realpath(os.environ["WINEPREFIX"])
LOG = os.path.join(PREFIX, "drive_c/byond-fix/logs/reconnect-guard.log")
RUN = os.path.join(PREFIX, "run-byond.sh")
CACHE_GLOB = os.path.join(PREFIX, "drive_c/users/*/Documents/BYOND/cache")

urls = {}  # pid -> byond:// с которым клиент запущен


def log(msg):
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def notify(msg):
    try:
        subprocess.run(["notify-send", "-a", "BYOND", "BYOND", msg], timeout=5,
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    except (OSError, subprocess.SubprocessError):
        pass


def in_prefix(pid):
    try:
        env = open("/proc/%d/environ" % pid, "rb").read().split(b"\0")
    except OSError:
        return False
    return any(e.startswith(b"WINEPREFIX=") and os.path.realpath(e[11:].decode()) == PREFIX
               for e in env)


def byond_procs():
    res = {}
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        try:
            cmd = open("/proc/%s/cmdline" % d, "rb").read().replace(b"\0", b" ").decode(errors="replace")
        except OSError:
            continue
        if re.search(r"\\BYOND\\bin\\(byond|dreamseeker)\.exe", cmd) and in_prefix(int(d)):
            res[int(d)] = cmd
    return res


def proc_age(pid):
    try:
        start = int(open("/proc/%d/stat" % pid).read().rsplit(")", 1)[1].split()[19])
        up = float(open("/proc/uptime").read().split()[0])
        return up - start / os.sysconf("SC_CLK_TCK")
    except (OSError, ValueError, IndexError):
        return 0


def server_from_socket(pid, only_client):
    # сокеты Wine часто числятся за wineserver, поэтому если клиент один, берём и их
    out = subprocess.run(["ss", "-Htnp", "state", "established"], capture_output=True, text=True).stdout
    found = set()
    for line in out.splitlines():
        f = line.split()
        if len(f) < 5 or f[3].startswith(("127.", "[::1]")):
            continue
        host, _, port = f[3].rpartition(":")
        if port in ("80", "443") or not port.isdigit():
            continue
        users = " ".join(f[4:])
        if "pid=%d," % pid in users or (only_client and "wineserver" in users and "dreamseeker" not in users):
            found.add((host.strip("[]"), int(port)))
    return found.pop() if len(found) == 1 else None


def clients(procs):
    """(host, port) -> [pid, ...]"""
    ds = {pid: cmd for pid, cmd in procs.items() if "dreamseeker.exe" in cmd}
    res = {}
    for pid, cmd in ds.items():
        m = re.search(r"dreamseeker\.exe\s+(byond://\S+)", cmd)
        if not m:
            continue
        urls[pid] = m.group(1)
        hp = re.fullmatch(r"byond://([^:/\s]+):(\d+)/?", m.group(1))
        if hp:
            try:
                addr = (socket.gethostbyname(hp.group(1)), int(hp.group(2)))
            except OSError:
                addr = None
        else:
            # ссылка хаба вида byond://BYOND.world.123
            addr = server_from_socket(pid, len(ds) == 1)
        if addr:
            res.setdefault(addr, []).append(pid)
    return res


_x11_err = None


def _dreamseeker_windows(d, win, depth=0):
    # прямые потомки корня, а у WM с рамками (KWin, Mutter) окно клиента лежит
    # внутри рамки без WM_CLASS, поэтому спускаемся на пару уровней
    for w in d.children(win):
        cls = d.prop(w, "WM_CLASS")
        if cls is None:
            if depth < 2:
                yield from _dreamseeker_windows(d, w, depth + 1)
        elif cls.split(b"\0")[0] == b"dreamseeker.exe" and d.viewable(w):
            yield w


def window_titles():
    """unix PID -> заголовок видимого окна dreamseeker.exe, через X11 в любом окружении.
    Если окон у процесса несколько, непустой заголовок важнее."""
    res = {}
    try:
        d = x11.Display()
        try:
            for w in _dreamseeker_windows(d, d.root):
                pid = d.pid(w)
                title = (d.prop(w, "_NET_WM_NAME") or b"").decode("utf-8", "replace")
                if pid and (pid not in res or title):
                    res[pid] = title
        finally:
            d.close()
    except (OSError, ConnectionError, struct.error) as e:
        global _x11_err
        if str(e) != _x11_err:  # без DISPLAY это было бы раз в секунду
            log("X11: %s, правила по заголовку окна не работают" % e)
            _x11_err = str(e)
    return res


def unix_pid(xid):
    try:
        d = x11.Display()
        try:
            return d.pid(xid)
        finally:
            d.close()
    except (OSError, ConnectionError, struct.error):
        return None


def server_up(host, port):
    q = b"?ping"
    pkt = b"\x00\x83" + struct.pack(">H", len(q) + 6) + b"\x00" * 5 + q + b"\x00"
    try:
        with socket.create_connection((host, port), 5) as c:
            c.settimeout(5)
            c.sendall(pkt)
            return c.recv(4)[:2] == b"\x00\x83"
    except OSError:
        return False


def recv_queues(host, port):
    out = subprocess.run(["ss", "-Htn", "state", "established", "dst", "%s:%d" % (host, port)],
                         capture_output=True, text=True).stdout
    res = {}
    for line in out.splitlines():
        f = line.split()  # Recv-Q Send-Q Local Peer
        if len(f) >= 4:
            res[f[2]] = int(f[0])
    return res


_skin = {}


def skin_pos(name):
    # pos окна из скина сервера, который лежит в кэше BYOND
    files = []
    for cache in glob.glob(CACHE_GLOB):
        files += glob.glob(os.path.join(cache, "http_cache.rsc")) + glob.glob(os.path.join(cache, "byond*.rsc"))
    for f in files:
        try:
            key = (f, os.path.getmtime(f))
        except OSError:
            continue
        if key not in _skin:
            pos = None
            try:
                d = open(f, "rb").read()
                i = d.rfind(b'window "%s"' % name.encode())
                if i >= 0:
                    m = re.search(rb"pos = (-?\d+),(-?\d+)", d[i:i + 400])
                    if m:
                        pos = (int(m.group(1)), int(m.group(2)))
            except OSError:
                pass
            _skin[key] = pos
        if _skin[key]:
            return _skin[key]
    return None


def browsers():
    env = dict(os.environ, WINEDEBUG="-all")
    try:
        out = subprocess.run([os.environ.get("WINE", "wine"), "C:\\byond-fix\\browsers.exe"],
                             capture_output=True, env=env, timeout=30).stdout.decode("utf-8", "replace")
    except (OSError, subprocess.SubprocessError):
        return {}, []
    titles, wins = {}, []
    for line in out.splitlines():
        f = line.split(" ", 3)
        if f[0] == "T" and len(f) == 4:
            xid, title = int(f[2], 16), f[3].strip()
            # окон без заголовка у процесса может быть несколько, X-окно годится любое
            if int(f[1]) not in titles or title:
                titles[int(f[1])] = (xid, title)
        elif f[0] == "B":
            g = line.split(" ", 7)
            if len(g) == 8:
                wins.append((int(g[1]), int(g[2]), int(g[3]), int(g[4]), int(g[5]), g[7].strip()))
    return titles, wins


def say_state(winpid):
    """-> ('ok' | 'blank' | None, X-окно клиента, заголовок)"""
    pos = skin_pos("tgui_say")
    titles, wins = browsers()
    xid, title = titles.get(winpid, (0, None))
    if not pos or winpid not in titles and not any(w[0] == winpid for w in wins):
        return None, xid, title
    for wp, x, y, w, h, url in wins:
        if wp == winpid and (x, y) == pos:
            return ("blank" if url == "about:blank" else "ok"), xid, title
    return None, xid, title


def restart(host, port, pid, pids, why):
    # если к серверу подключено несколько клиентов, лишний просто закрываем
    relaunch = len(pids) == 1
    log("%s:%d клиент %d завис (%s) -> %s" % (host, port, pid, why,
        "перезапуск" if relaunch else "закрываю (есть другой клиент)"))
    if relaunch:
        notify("Переподключаюсь: " + why)
    try:
        os.kill(pid, signal.SIGKILL)
    except OSError as e:
        log("  kill: %s" % e)
    if relaunch:
        time.sleep(2)
        subprocess.Popen(["sh", RUN, urls.get(pid) or "byond://%s:%d" % (host, port)],
                         stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)


class Guard:
    def __init__(self):
        self.queues = {}     # (host, port, local) -> (recvq, since)
        self.notitle = {}    # pid -> since
        self.say_seen = {}   # tgui_say.html -> mtime
        self.say_restarts = []

    def check_sockets(self, cl, now):
        live = set()
        acted = False
        for (host, port), pids in cl.items():
            for local, q in recv_queues(host, port).items():
                key = (host, port, local)
                live.add(key)
                if q == 0:
                    self.queues.pop(key, None)
                    continue
                prev = self.queues.get(key)
                if not prev or prev[0] != q:
                    self.queues[key] = (q, now)
                    continue
                if now - prev[1] < STUCK:
                    continue
                self.queues.pop(key, None)
                if len(pids) == 1:
                    pid = pids[0]
                else:
                    # несколько клиентов: завис тот, у кого окно без заголовка
                    empty = [p for p in pids if window_titles().get(p) == ""]
                    if len(empty) != 1:
                        log("%s:%d %s: %d байт не читаются, клиентов %d, зависший не определён"
                            % (host, port, local, q, len(pids)))
                        continue
                    pid = empty[0]
                restart(host, port, pid, pids, "%d байт в %s не читаются %d с" % (q, local, now - prev[1]))
                acted = True
                break
        for key in list(self.queues):
            if key not in live:
                del self.queues[key]
        return acted

    def check_titles(self, cl, procs, titles, now):
        acted = False
        for (host, port), pids in cl.items():
            for pid in pids:
                if titles.get(pid) != "" or proc_age(pid) < GRACE:
                    self.notitle.pop(pid, None)
                    continue
                since = self.notitle.setdefault(pid, now)
                if now - since < STUCK or not server_up(host, port):
                    continue
                self.notitle.pop(pid, None)
                restart(host, port, pid, pids, "окно без заголовка %d с, сервер отвечает" % (now - since))
                acted = True
        for pid in list(self.notitle):
            if pid not in procs:
                del self.notitle[pid]
        return acted

    def check_say(self, cl, now):
        # момент входа = появление tgui_say.html в cache/tmp<Windows PID>
        self.say_restarts = [t for t in self.say_restarts if now - t < 600]
        delay = SAY_DELAY_SLOW if len(self.say_restarts) >= 3 else SAY_DELAY
        for cache in glob.glob(CACHE_GLOB):
            try:
                tmps = [d for d in os.listdir(cache) if re.fullmatch(r"tmp\d+", d)]
            except OSError:
                continue
            for d in tmps:
                f = os.path.join(cache, d, "tgui_say.html")
                try:
                    mt = os.path.getmtime(f)
                except OSError:
                    continue
                if self.say_seen.get(f) == mt or now - mt > 600 or now - mt < delay:
                    continue
                self.say_seen[f] = mt
                st, xid, title = say_state(int(d[3:]))
                if st != "blank":
                    continue
                # Windows PID -> unix PID: winex11 пишет его в _NET_WM_PID X-окна
                pid = unix_pid(xid) if xid else None
                if not pid:
                    log("tgui-say пустое у %s, но клиент не определён (окно %#x, заголовок %r)"
                        % (d, xid, title))
                    continue
                addr = [(h, pt, ps) for (h, pt), ps in cl.items() if pid in ps]
                if not addr:
                    continue
                h, pt, ps = addr[0]
                self.say_restarts.append(now)
                if len(self.say_restarts) == 3:
                    log("3 перезапуска по tgui-say за 10 минут: дальше жду %d с вместо %d" % (SAY_DELAY_SLOW, SAY_DELAY))
                restart(h, pt, pid, ps, "окно ввода tgui-say пустое %d с после загрузки" % (now - mt))

    def run(self):
        log("старт, префикс %s" % PREFIX)
        idle = 0
        while idle < 60:
            procs = byond_procs()
            if not any("byond.exe" in c for c in procs.values()):
                idle += 1
                time.sleep(POLL)
                continue
            idle = 0
            now = time.time()
            cl = clients(procs)
            if not self.check_sockets(cl, now):
                titles = window_titles()
                if not self.check_titles(cl, procs, titles, now):
                    self.check_say(cl, now)
            time.sleep(POLL)
        log("byond.exe не запущен, выход")


if __name__ == "__main__":
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    lock = open(LOG + ".lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        sys.exit(0)
    Guard().run()
