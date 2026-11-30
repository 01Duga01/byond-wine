#!/usr/bin/env python3
# Раз в полчаса подрезает чат (browseroutput.html) до последних 100 сообщений через
# отладочный порт WebView2. Иначе за пару часов рендерер чата сильно разрастается.
# Настраивается через BYOND_CHAT_INTERVAL и BYOND_CHAT_KEEP, --now чистит сразу.
import fcntl
import os
import sys
import time

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import cdp  # noqa: E402

INTERVAL = int(os.environ.get("BYOND_CHAT_INTERVAL", "1800"))
KEEP = int(os.environ.get("BYOND_CHAT_KEEP", "100"))
POLL = 10

PREFIX = os.path.realpath(os.environ["WINEPREFIX"])
LOG = os.path.join(PREFIX, "drive_c/byond-fix/logs/chat-cleaner.log")

# то же, что делают clearChat/pruneMessages в tgui-panel
TRIM_JS = """(() => {
  const r = window.__chatRenderer__;
  if (!r || !r.visibleMessages) return null;
  const keep = %d;
  const vis = r.visibleMessages;
  const n = Math.max(0, vis.length - keep);
  if (keep === 0 && typeof r.clearChat === 'function') { r.clearChat(); return [n, 0]; }
  for (let i = 0; i < n; i++) {
    const m = vis[i];
    if (m.node && m.node !== 'pruned' && m.node.parentNode) m.node.parentNode.removeChild(m.node);
    m.node = 'pruned';
  }
  r.visibleMessages = vis.slice(n);
  r.messages = r.messages.filter(m => m.node !== 'pruned');
  return [n, r.visibleMessages.length];
})()"""


def log(msg):
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    with open(LOG, "a") as f:
        f.write(time.strftime("%Y-%m-%d %H:%M:%S ") + msg + "\n")


def byond_running():
    for d in os.listdir("/proc"):
        if not d.isdigit():
            continue
        try:
            if b"\\BYOND\\bin\\byond.exe" not in open("/proc/%s/cmdline" % d, "rb").read():
                continue
            env = open("/proc/%s/environ" % d, "rb").read().split(b"\0")
        except OSError:
            continue
        if any(e.startswith(b"WINEPREFIX=") and os.path.realpath(e[11:].decode()) == PREFIX for e in env):
            return True
    return False


def clean():
    try:
        pages = [t for t in cdp.targets()
                 if t.get("type") == "page" and t.get("url", "").endswith("/browseroutput.html")]
    except OSError as e:
        log("отладочный порт недоступен: %s" % e)
        return
    for t in pages:
        try:
            s = cdp.Session(t["webSocketDebuggerUrl"])
            try:
                res = s.eval(TRIM_JS % KEEP)
            finally:
                s.close()
        except (OSError, RuntimeError, ConnectionError, ValueError) as e:
            log("ошибка очистки: %s" % e)
            continue
        if res is None:
            log("рендерер чата не найден")
        elif res[0]:
            log("удалено сообщений: %d, осталось: %d" % tuple(res))


def main():
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    lock = open(LOG + ".lock", "w")
    try:
        fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
    except OSError:
        return
    log("старт: каждые %d с, оставлять %d" % (INTERVAL, KEEP))
    idle = 0
    next_clean = time.time() + INTERVAL
    while idle < 6:
        if not byond_running():
            idle += 1
        else:
            idle = 0
            if time.time() >= next_clean:
                clean()
                next_clean = time.time() + INTERVAL
        time.sleep(POLL)
    log("byond.exe не запущен, выход")


if __name__ == "__main__":
    if sys.argv[1:2] == ["--now"]:
        clean()
    else:
        main()
