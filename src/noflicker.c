/* BYOND вешает WS_EX_TRANSPARENT на контейнеры браузеров поверх карты, Wine такие
 * окна не вырезает из области D3D, и карта их затирает -> мерцание. Снимаем флаг.
 *
 * Заодно следим за режимом экрана: иногда он сам уезжает в 800x600 (похоже, DXVK)
 * и игра рисуется в углу. Возвращаем родной и пишем в modechange.log, чтобы
 * когда-нибудь поймать, кто его меняет. */
#include <windows.h>
#include <tlhelp32.h>
#include <stdio.h>
#include <string.h>

#define LOG_PATH "C:\\byond-fix\\modechange.log"

static FILE *logf;

/* Скрытая панель браузера (например, экран лобби после входа в раунд) не
 * уничтожается, и Wine 11.23 время от времени выводит её кадры поверх карты.
 * Пока панель скрыта, держим её далеко за пределами родителя, а старое место
 * помним в свойствах окна. Как только BYOND её покажет, возвращаем обратно. */
#define AWAY (-30000)
#define PROP_X "byondfix_x"
#define PROP_Y "byondfix_y"

static POINT client_pos(HWND h)
{
    RECT r;
    POINT p;
    GetWindowRect(h, &r);
    p.x = r.left;
    p.y = r.top;
    ScreenToClient(GetParent(h), &p);
    return p;
}

static void park(HWND h)
{
    BOOL visible = (GetWindowLongA(h, GWL_STYLE) & WS_VISIBLE) != 0;
    POINT p = client_pos(h);
    BOOL away = p.x == AWAY && p.y == AWAY;

    if (!visible && !away) {
        /* смещение храним +1, чтобы отличать (0,0) от отсутствия свойства */
        SetPropA(h, PROP_X, (HANDLE)(LONG_PTR)(p.x + 1));
        SetPropA(h, PROP_Y, (HANDLE)(LONG_PTR)(p.y + 1));
        SetWindowPos(h, NULL, AWAY, AWAY, 0, 0, SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
    } else if (visible && GetPropA(h, PROP_X)) {
        if (away)
            SetWindowPos(h, NULL, (int)(LONG_PTR)GetPropA(h, PROP_X) - 1,
                         (int)(LONG_PTR)GetPropA(h, PROP_Y) - 1, 0, 0,
                         SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        RemovePropA(h, PROP_X);
        RemovePropA(h, PROP_Y);
    }
}

static BOOL is_browser_pane(HWND h)
{
    char cls[32];
    if (!(GetWindowLongA(h, GWL_STYLE) & WS_CHILD)) return FALSE;
    if (!GetClassNameA(h, cls, sizeof(cls)) || strcmp(cls, "#32770")) return FALSE;
    return FindWindowExA(h, NULL, "Chrome_WidgetWin_0", NULL) != NULL;
}

static BOOL CALLBACK fix_child(HWND h, LPARAM l)
{
    LONG ex;
    if (!is_browser_pane(h)) return TRUE;
    ex = GetWindowLongA(h, GWL_EXSTYLE);
    if (ex & WS_EX_TRANSPARENT)
        SetWindowLongA(h, GWL_EXSTYLE, ex & ~WS_EX_TRANSPARENT);
    park(h);
    return TRUE;
}

/* Показ панели ловим событием, чтобы вернуть её сразу, а не через полсекунды */
static void CALLBACK on_show(HWINEVENTHOOK hook, DWORD ev, HWND h, LONG obj, LONG child,
                             DWORD thread, DWORD time)
{
    if (obj != OBJID_WINDOW || !h || !is_browser_pane(h)) return;
    park(h);
}

static BOOL CALLBACK fix_top(HWND h, LPARAM l)
{
    EnumChildWindows(h, fix_child, 0);
    return TRUE;
}

static BOOL byond_running(void)
{
    PROCESSENTRY32 pe = { sizeof(pe) };
    BOOL found = FALSE;
    HANDLE snap = CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0);
    if (snap == INVALID_HANDLE_VALUE) return TRUE;
    if (Process32First(snap, &pe)) do {
        if (!_stricmp(pe.szExeFile, "byond.exe") || !_stricmp(pe.szExeFile, "dreamseeker.exe")) { found = TRUE; break; }
    } while (Process32Next(snap, &pe));
    CloseHandle(snap);
    return found;
}

static void logmsg(const char *fmt, ...)
{
    SYSTEMTIME t;
    va_list ap;
    if (!logf && !(logf = fopen(LOG_PATH, "a"))) return;
    GetLocalTime(&t);
    fprintf(logf, "%04d-%02d-%02d %02d:%02d:%02d.%03d ", t.wYear, t.wMonth, t.wDay,
            t.wHour, t.wMinute, t.wSecond, t.wMilliseconds);
    va_start(ap, fmt);
    vfprintf(logf, fmt, ap);
    va_end(ap);
    fputc('\n', logf);
    fflush(logf);
}

static BOOL CALLBACK log_top(HWND h, LPARAM l)
{
    char title[128], cls[64];
    RECT r;
    DWORD pid;
    if (!IsWindowVisible(h)) return TRUE;
    GetWindowTextA(h, title, sizeof(title));
    GetClassNameA(h, cls, sizeof(cls));
    GetWindowRect(h, &r);
    GetWindowThreadProcessId(h, &pid);
    logmsg("  окно pid=%lu %s '%s' %ld,%ld %ldx%ld style=%08lx ex=%08lx%s%s", pid, cls, title,
           r.left, r.top, r.right - r.left, r.bottom - r.top,
           GetWindowLongA(h, GWL_STYLE), GetWindowLongA(h, GWL_EXSTYLE),
           h == GetForegroundWindow() ? " [фокус]" : "", IsZoomed(h) ? " [развёрнуто]" : "");
    return TRUE;
}

static DWORD want_w, want_h;
static int resets;  /* за последнюю минуту */
static DWORD resets_since;

static void watch_mode(void)
{
    DEVMODEA d = { 0 };
    d.dmSize = sizeof(d);
    if (!EnumDisplaySettingsA(NULL, ENUM_CURRENT_SETTINGS, &d)) return;
    if (d.dmPelsWidth == want_w && d.dmPelsHeight == want_h) return;

    if (GetTickCount() - resets_since > 60000) { resets = 0; resets_since = GetTickCount(); }
    if (resets == 5) {
        logmsg("режим сбрасывали 5 раз за минуту и его снова меняют, больше не трогаю до следующей минуты");
        resets++;
    }
    if (resets > 5) return;

    logmsg("режим экрана сменился на %lux%lu@%lu (ожидался %lux%lu)", d.dmPelsWidth, d.dmPelsHeight,
           d.dmDisplayFrequency, want_w, want_h);
    EnumWindows(log_top, 0);
    logmsg("  сброс: ChangeDisplaySettings(NULL)=%ld", ChangeDisplaySettingsA(NULL, 0));
    EnumDisplaySettingsA(NULL, ENUM_CURRENT_SETTINGS, &d);
    if (d.dmPelsWidth != want_w || d.dmPelsHeight != want_h) {
        DEVMODEA n = { 0 };
        n.dmSize = sizeof(n);
        n.dmPelsWidth = want_w;
        n.dmPelsHeight = want_h;
        n.dmFields = DM_PELSWIDTH | DM_PELSHEIGHT;
        logmsg("  сброс явно на %lux%lu=%ld", want_w, want_h, ChangeDisplaySettingsA(&n, 0));
    }
    resets++;
}

int WINAPI WinMain(HINSTANCE a, HINSTANCE b, LPSTR c, int d)
{
    int idle = 0;
    DEVMODEA m = { 0 };
    CreateMutexA(NULL, TRUE, "byond-noflicker");
    if (GetLastError() == ERROR_ALREADY_EXISTS) return 0;

    /* текущий мог уже уехать, поэтому берём самый большой из списка */
    m.dmSize = sizeof(m);
    for (DWORD i = 0; EnumDisplaySettingsA(NULL, i, &m); i++)
        if (m.dmPelsWidth * m.dmPelsHeight > want_w * want_h) { want_w = m.dmPelsWidth; want_h = m.dmPelsHeight; }
    resets_since = GetTickCount();

    SetWinEventHook(EVENT_OBJECT_SHOW, EVENT_OBJECT_SHOW, NULL, on_show, 0, 0,
                    WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS);

    while (idle < 60) {
        DWORD until = GetTickCount() + 500;
        MSG msg;
        EnumWindows(fix_top, 0);
        if (want_w) watch_mode();
        idle = byond_running() ? 0 : idle + 1;
        /* полсекунды до следующего обхода, но события показа обрабатываем сразу */
        for (;;) {
            DWORD now = GetTickCount();
            if ((LONG)(until - now) <= 0) break;
            MsgWaitForMultipleObjects(0, NULL, FALSE, until - now, QS_ALLINPUT);
            while (PeekMessageA(&msg, NULL, 0, 0, PM_REMOVE)) DispatchMessageA(&msg);
        }
    }
    return 0;
}
